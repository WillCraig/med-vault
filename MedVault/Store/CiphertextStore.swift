// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftData

/// Supplies sealed-record key material while the vault is unlocked.
/// `VaultSession` conforms; tests inject fixed/locked material.
protocol RecordKeyMaterialProviding {
    func recordKeyMaterial() throws -> VaultRecordKeyMaterial
}

extension VaultSession: RecordKeyMaterialProviding {}

/// Ciphertext-only record store (SPEC §3, decided): SwiftData is used
/// purely as a transactional container for individually AES-256-GCM-
/// sealed records (`SealedRecord` + `RecordSealer`). No plaintext PHI
/// — names included — ever reaches the store file, its WAL/journal
/// sidecars, `UserDefaults`, logs, or Spotlight; this type writes
/// nothing anywhere except the store directory.
///
/// Hardening, all defence-in-depth beside the per-record encryption:
/// - store directory is `NSFileProtectionComplete` and excluded from
///   backup (the store file too, best-effort after creation);
/// - `cloudKitDatabase: .none` is set explicitly — no sync of any kind;
/// - a store file whose first bytes are not a SQLite database is
///   refused *before* SwiftData opens it, and on any open failure the
///   original file is preserved untouched — never deleted, never
///   overwritten with an empty vault (SPEC §1 fail-closed);
/// - every operation requires an unlocked vault; while locked, all
///   reads/writes throw `StoreError.vaultLocked`.
///
/// Plaintext record bytes are the caller's serialized domain payload
/// (the four-layer domain model itself lands separately, SPEC §4);
/// this layer seals/opens opaque bytes per record identity.
@MainActor
final class CiphertextStore {
    let directory: URL
    let storeURL: URL

    /// Internal (not private) so `@testable` security tests can audit
    /// raw rows on disk. Production code must go through the methods.
    let container: ModelContainer
    let context: ModelContext

    private let keyProvider: RecordKeyMaterialProviding

    /// First 16 bytes of every SQLite 3 database file.
    private static let sqliteHeader = Data("SQLite format 3\u{00}".utf8)

    init(directory: URL, keyMaterialProvider: RecordKeyMaterialProviding) throws {
        self.directory = directory
        self.storeURL = directory.appendingPathComponent(StoreInfo.storeFileName)
        self.keyProvider = keyMaterialProvider

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        Self.excludeFromBackup(directory)
        Self.applyFileProtection(to: directory)

        // Fail closed on a corrupt store *before* opening it, so the
        // original bytes are preserved exactly for inspection/recovery.
        if FileManager.default.fileExists(atPath: storeURL.path) {
            try Self.validateSQLiteHeader(at: storeURL)
        }

        let schema = Schema([SealedRecord.self])
        let configuration = ModelConfiguration(
            "MedVaultStore",
            schema: schema,
            url: storeURL,
            cloudKitDatabase: .none
        )
        do {
            container = try ModelContainer(for: schema, configurations: [configuration])
        } catch {
            // Never delete or replace the existing store on failure.
            throw StoreError.corruptStore
        }
        context = ModelContext(container)

        Self.excludeFromBackup(directory)
        Self.applyFileProtection(to: directory)
        if FileManager.default.fileExists(atPath: storeURL.path) {
            Self.excludeFromBackup(storeURL)
            Self.applyFileProtection(to: storeURL)
        }
    }

    /// Default on-device store directory (Application Support/VaultStore).
    static func defaultDirectory(fileManager: FileManager = .default) -> URL {
        let base = fileManager.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(StoreInfo.storeDirectoryName, isDirectory: true)
    }

    // MARK: - Record operations

    /// Seals and stores `plaintext` under `recordID` (insert or update).
    /// Re-sealing always uses a fresh nonce and the current DEK epoch.
    func put(
        plaintext: Data,
        kind: RecordKind,
        recordID: UUID,
        schemaVersion: Int
    ) throws {
        let material = try keyMaterial()
        let sealed = try RecordSealer(keyID: material.keyID).seal(
            plaintext: plaintext,
            kind: kind,
            recordID: recordID,
            schemaVersion: schemaVersion,
            dekBox: material.dekBox
        )

        if let existing = try fetchRecord(recordID: recordID) {
            existing.kindRaw = kind.rawValue
            existing.schemaVersion = schemaVersion
            existing.keyID = material.keyID
            existing.nonce = sealed.nonce
            existing.ciphertext = sealed.ciphertext
        } else {
            context.insert(SealedRecord(
                recordID: recordID,
                kindRaw: kind.rawValue,
                schemaVersion: schemaVersion,
                keyID: material.keyID,
                nonce: sealed.nonce,
                ciphertext: sealed.ciphertext
            ))
        }
        try save()
    }

    /// Opens and returns the plaintext payload for `recordID`.
    /// The AAD is rebuilt from the *stored* kind/schema/keyID, so any
    /// tampering with those columns fails verification.
    func plaintext(recordID: UUID) throws -> (kind: RecordKind, data: Data) {
        let material = try keyMaterial()
        guard let record = try fetchRecord(recordID: recordID) else {
            throw StoreError.recordNotFound
        }
        guard let kind = RecordKind(rawValue: record.kindRaw) else {
            throw StoreError.unknownRecordKind
        }
        let data = try RecordSealer(keyID: record.keyID).open(
            payload: SealedPayload(nonce: record.nonce, ciphertext: record.ciphertext),
            kind: kind,
            recordID: record.recordID,
            schemaVersion: record.schemaVersion,
            dekBox: material.dekBox
        )
        return (kind: kind, data: data)
    }

    /// Deletes the record. Throws `recordNotFound` when absent.
    func delete(recordID: UUID) throws {
        guard let record = try fetchRecord(recordID: recordID) else {
            throw StoreError.recordNotFound
        }
        context.delete(record)
        try save()
    }

    /// Record UUIDs present in the store, optionally filtered by kind.
    /// UUIDs/kinds are AAD-bound metadata, not PHI (SPEC §3 bans
    /// plaintext names/content, which never leave the sealed payload).
    func recordIDs(kind: RecordKind? = nil) throws -> [UUID] {
        let records = try fetchAllRecords()
        return records
            .filter { kind == nil || $0.kindRaw == kind!.rawValue }
            .map { $0.recordID }
    }

    // MARK: - Internals

    private func keyMaterial() throws -> VaultRecordKeyMaterial {
        do {
            return try keyProvider.recordKeyMaterial()
        } catch {
            // Any provider failure while locked surfaces as vaultLocked
            // (the session throws VaultError.vaultLocked); never seal
            // or open without the unlocked DEK.
            throw StoreError.vaultLocked
        }
    }

    private func fetchRecord(recordID: UUID) throws -> SealedRecord? {
        var descriptor = FetchDescriptor<SealedRecord>(
            predicate: #Predicate<SealedRecord> { $0.recordID == recordID }
        )
        descriptor.fetchLimit = 1
        do {
            return try context.fetch(descriptor).first
        } catch {
            throw StoreError.corruptStore
        }
    }

    private func fetchAllRecords() throws -> [SealedRecord] {
        do {
            return try context.fetch(FetchDescriptor<SealedRecord>())
        } catch {
            throw StoreError.corruptStore
        }
    }

    private func save() throws {
        do {
            try context.save()
        } catch {
            context.rollback()
            throw StoreError.saveFailed
        }
    }

    /// Refuses a non-empty store file that is not a SQLite database.
    /// A zero-length file is SQLite's "new database" signal and is
    /// left for SwiftData to initialize.
    private static func validateSQLiteHeader(at url: URL) throws {
        guard let handle = try? FileHandle(forReadingFrom: url),
              let header = try? handle.read(upToCount: sqliteHeader.count)
        else {
            throw StoreError.corruptStore
        }
        defer { try? handle.close() }
        guard header.count == sqliteHeader.count, header == sqliteHeader else {
            throw StoreError.corruptStore
        }
    }

    private static func excludeFromBackup(_ url: URL) {
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var copy = url
        try? copy.setResourceValues(values)
    }

    /// Best-effort `NSFileProtectionComplete`. On the macOS-hosted
    /// simulator filesystem the attribute may be a no-op; the
    /// per-record AES-256-GCM sealing is the encryption claim either
    /// way (SPEC §3: Data Protection is defence-in-depth).
    private static func applyFileProtection(to url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: StoreInfo.dataProtectionClass],
            ofItemAtPath: url.path
        )
    }
}
