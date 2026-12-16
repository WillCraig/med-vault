// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftData
import XCTest

@testable import MedVault

/// Security regression pins for the ciphertext-only store (issue #3, SPEC §3):
/// no plaintext PHI (medication names included) in the store file or any
/// sidecar, corrupt stores preserved untouched, locked vault refuses
/// reads/writes, and on-disk tampering/transplant/downgrade all fail
/// GCM verification closed.

private final class SecFixedKeyProvider: RecordKeyMaterialProviding {
    let keyID = UUID()
    let box = DataEncryptionKeyBox()

    init(dek: Data) throws {
        try box.store(dek)
    }

    func recordKeyMaterial() throws -> VaultRecordKeyMaterial {
        guard box.isAvailable else { throw VaultError.vaultLocked }
        return VaultRecordKeyMaterial(keyID: keyID, dekBox: box)
    }
}

@MainActor
final class CiphertextStoreSecurityTests: XCTestCase {
    private let dek = Data((0..<32).map { UInt8(truncatingIfNeeded: $0 * 9 + 4) })

    private func withTempDirectory(_ body: (URL) throws -> Void) rethrows {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MedVaultStoreSec-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        try body(dir)
    }

    private func makeStore(at dir: URL) throws -> (store: CiphertextStore, provider: SecFixedKeyProvider) {
        let provider = try SecFixedKeyProvider(dek: dek)
        return (try CiphertextStore(directory: dir, keyMaterialProvider: provider), provider)
    }

    private func rawRecord(_ store: CiphertextStore, id: UUID) throws -> SealedRecord {
        let descriptor = FetchDescriptor<SealedRecord>(
            predicate: #Predicate<SealedRecord> { $0.recordID == id }
        )
        return try XCTUnwrap(store.context.fetch(descriptor).first)
    }

    // MARK: - No plaintext PHI on disk

    func testNoPlaintextMarkerInStoreFilesSidecarsOrDefaults() throws {
        try withTempDirectory { dir in
            let (store, _) = try makeStore(at: dir)
            let markers = [
                "SYNTHETIC-MEDICATION-NAME-ZORBLAX-500mg",
                "SYNTHETIC-PRESCRIBER-NOTE-XYZ",
            ]
            let defaultsBefore = UserDefaults.standard.dictionaryRepresentation()

            try store.put(
                plaintext: Data("\(markers[0]) take at bedtime".utf8),
                kind: .medication, recordID: UUID(), schemaVersion: 1
            )
            try store.put(
                plaintext: Data(markers[1].utf8),
                kind: .notes, recordID: UUID(), schemaVersion: 1
            )

            // Every file in the store directory (db, -wal, -shm,
            // journal, ...) must be free of plaintext markers.
            let enumerator = FileManager.default.enumerator(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey]
            )
            var filesSeen: [URL] = []
            while let url = enumerator?.nextObject() as? URL {
                let values = try url.resourceValues(forKeys: [.isRegularFileKey])
                guard values.isRegularFile == true else { continue }
                filesSeen.append(url)
                let contents = try Data(contentsOf: url)
                for marker in markers {
                    XCTAssertNil(
                        contents.range(of: Data(marker.utf8)),
                        "plaintext marker leaked into \(url.lastPathComponent)"
                    )
                }
            }
            XCTAssertFalse(filesSeen.isEmpty, "audit found no store files to inspect")

            // Raw rows likewise contain only sealed bytes.
            let rows = try store.context.fetch(FetchDescriptor<SealedRecord>())
            XCTAssertEqual(rows.count, 2)
            for row in rows {
                for marker in markers {
                    XCTAssertNil(row.ciphertext.range(of: Data(marker.utf8)))
                    XCTAssertNil(row.nonce.range(of: Data(marker.utf8)))
                }
            }

            // The store never writes UserDefaults.
            let defaultsAfter = UserDefaults.standard.dictionaryRepresentation()
            XCTAssertEqual(Set(defaultsBefore.keys), Set(defaultsAfter.keys))
        }
    }

    func testStoreDirectoryExcludedFromBackup() throws {
        try withTempDirectory { dir in
            _ = try makeStore(at: dir)
            let values = try dir.resourceValues(forKeys: [.isExcludedFromBackupKey])
            XCTAssertEqual(values.isExcludedFromBackup, true)
            XCTAssertTrue(StoreInfo.isCiphertextOnly)
            XCTAssertTrue(StoreInfo.isOnDeviceOnly)
            XCTAssertFalse(StoreInfo.cloudKitEnabled)
            XCTAssertEqual(StoreInfo.dataProtectionClass, .complete)
        }
    }

    // MARK: - Corrupt store fails closed and is preserved

    func testCorruptStoreHeaderRejectedAndFilePreserved() throws {
        try withTempDirectory { dir in
            let (store, provider) = try makeStore(at: dir)
            try store.put(plaintext: Data("precious".utf8), kind: .medication, recordID: UUID(), schemaVersion: 1)

            let storeURL = store.storeURL
            let garbage = Data("NOT-A-SQLITE-DATABASE-\(UUID())".utf8)
            try garbage.write(to: storeURL)

            XCTAssertThrowsError(try CiphertextStore(directory: dir, keyMaterialProvider: provider)) { error in
                XCTAssertEqual(error as? StoreError, .corruptStore)
            }
            // Original (corrupt) bytes preserved exactly — never
            // deleted or overwritten with an empty vault.
            XCTAssertEqual(try Data(contentsOf: storeURL), garbage)
        }
    }

    // MARK: - Locked vault

    func testLockedVaultRefusesReadAndWrite() throws {
        try withTempDirectory { dir in
            let (store, provider) = try makeStore(at: dir)
            let id = UUID()
            try store.put(plaintext: Data("locked-away".utf8), kind: .medication, recordID: id, schemaVersion: 1)

            provider.box.wipe()
            XCTAssertThrowsError(try store.plaintext(recordID: id)) {
                XCTAssertEqual($0 as? StoreError, .vaultLocked)
            }
            XCTAssertThrowsError(try store.put(
                plaintext: Data("nope".utf8), kind: .medication, recordID: id, schemaVersion: 1
            )) {
                XCTAssertEqual($0 as? StoreError, .vaultLocked)
            }
        }
    }

    // MARK: - On-disk tamper / transplant / downgrade

    private func tamperCase(_ mutate: (CiphertextStore, UUID, UUID) throws -> Void) throws {
        try withTempDirectory { dir in
            let (store, _) = try makeStore(at: dir)
            let idA = UUID()
            let idB = UUID()
            try store.put(plaintext: Data("record-A".utf8), kind: .medication, recordID: idA, schemaVersion: 1)
            try store.put(plaintext: Data("record-B".utf8), kind: .medication, recordID: idB, schemaVersion: 1)

            try mutate(store, idA, idB)
            try store.context.save()

            XCTAssertThrowsError(try store.plaintext(recordID: idA)) { error in
                XCTAssertEqual(error as? StoreError, .decryptionFailed)
            }
        }
    }

    func testTamperedCiphertextFails() throws {
        try tamperCase { store, idA, _ in
            let record = try rawRecord(store, id: idA)
            var bytes = record.ciphertext
            bytes[0] ^= 0xFF
            record.ciphertext = bytes
        }
    }

    func testTamperedNonceFails() throws {
        try tamperCase { store, idA, _ in
            let record = try rawRecord(store, id: idA)
            var bytes = record.nonce
            bytes[0] ^= 0xFF
            record.nonce = bytes
        }
    }

    func testTransplantedCiphertextFails() throws {
        try tamperCase { store, idA, idB in
            let a = try rawRecord(store, id: idA)
            let b = try rawRecord(store, id: idB)
            let swappedNonce = b.nonce
            let swappedCiphertext = b.ciphertext
            a.nonce = swappedNonce
            a.ciphertext = swappedCiphertext
        }
    }

    func testSchemaDowngradeFails() throws {
        try tamperCase { store, idA, _ in
            let record = try rawRecord(store, id: idA)
            record.schemaVersion = 0
        }
    }

    func testKindSwapFails() throws {
        try tamperCase { store, idA, _ in
            let record = try rawRecord(store, id: idA)
            record.kindRaw = RecordKind.notes.rawValue
        }
    }

    func testKeyIDSwapFails() throws {
        try tamperCase { store, idA, _ in
            let record = try rawRecord(store, id: idA)
            record.keyID = UUID()
        }
    }
}
