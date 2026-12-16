// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Kinds of individually sealed records (SPEC §3–§4). The raw value is
/// bound into each record's AAD and stored in plaintext alongside the
/// ciphertext — kinds are structure, not PHI; names and all other
/// record content live only inside the sealed payload.
enum RecordKind: String, Codable, CaseIterable {
    case medication
    case course
    case scheduleRevision = "schedule_revision"
    case doseEvent = "dose_event"
    case notes
}

/// Store failures. Every case fails closed: no plaintext fallback, no
/// silent re-key, and a corrupt store is preserved untouched (SPEC §1, §3).
enum StoreError: Error, Equatable {
    /// The vault is locked; no DEK is available to seal/open records.
    case vaultLocked
    /// The store cannot be opened/read. The original file is preserved.
    case corruptStore
    /// AES-256-GCM verification failed (tamper, transplant, wrong DEK,
    /// AAD mismatch). Deliberately indistinguishable across causes.
    case decryptionFailed
    /// Sealing failed in CryptoKit (should not happen with a valid DEK).
    case sealingFailed
    /// No record exists for the requested UUID.
    case recordNotFound
    /// A stored record's kind is not a known `RecordKind`.
    case unknownRecordKind
    /// Saving changes to the store failed.
    case saveFailed
}

/// A sealed record payload: fresh 96-bit nonce plus ciphertext with
/// the 16-byte GCM tag appended. Contains no plaintext.
struct SealedPayload: Equatable {
    let nonce: Data
    let ciphertext: Data
}

/// Seals and opens individual records with AES-256-GCM under the DEK
/// (SPEC §3, decided):
///
/// - fresh random 96-bit nonce per encryption;
/// - AAD binds domain + format version + record kind + record UUID +
///   schema version + key ID, so ciphertext cannot be transplanted
///   between records/kinds/keys or downgraded (anti-transplant /
///   anti-downgrade);
/// - plaintext exists only transiently in the caller while unlocked.
///
/// **AAD format v1** (`RecordSealer.aad`): the six components above in
/// order — domain string, `"v1"`, kind raw value, record UUID string,
/// schema version decimal string, key ID UUID string — each encoded
/// as a big-endian `UInt32` UTF-8 byte count followed by the UTF-8
/// bytes, concatenated. Length-prefixing makes component boundaries
/// unambiguous. Changing this encoding requires a format version bump.
struct RecordSealer {
    /// AAD domain component.
    static let aadDomain = "com.willcraig.medvault.record"
    /// Format version bound into the AAD.
    static let formatVersion = 1
    /// GCM nonce size in bytes (96-bit, SPEC §3).
    static let nonceByteCount = 12
    /// GCM tag size in bytes.
    static let tagByteCount = 16

    /// Key ID bound into the AAD at seal time. On open, the stored
    /// record's key ID is used, so tampering with that column also
    /// fails verification.
    let keyID: UUID

    /// Seals `plaintext` for the identified record.
    /// Throws `StoreError.vaultLocked` when the DEK box is empty.
    func seal(
        plaintext: Data,
        kind: RecordKind,
        recordID: UUID,
        schemaVersion: Int,
        dekBox: DataEncryptionKeyBox
    ) throws -> SealedPayload {
        let aad = Self.aad(
            kind: kind,
            recordID: recordID,
            schemaVersion: schemaVersion,
            keyID: keyID
        )
        let nonce = AES.GCM.Nonce()
        do {
            return try dekBox.withSymmetricKey { key in
                let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: aad)
                return SealedPayload(
                    nonce: Data(sealed.nonce),
                    ciphertext: sealed.ciphertext + sealed.tag
                )
            }
        } catch let error as VaultError where error == .vaultLocked {
            throw StoreError.vaultLocked
        } catch is VaultError {
            throw StoreError.sealingFailed
        } catch {
            throw StoreError.sealingFailed
        }
    }

    /// Opens a sealed payload. Any verification failure — tampered
    /// nonce/ciphertext/tag, mismatched kind/UUID/schema/keyID, wrong
    /// DEK — throws the single `StoreError.decryptionFailed`.
    func open(
        payload: SealedPayload,
        kind: RecordKind,
        recordID: UUID,
        schemaVersion: Int,
        dekBox: DataEncryptionKeyBox
    ) throws -> Data {
        guard payload.nonce.count == Self.nonceByteCount,
              payload.ciphertext.count > Self.tagByteCount
        else {
            throw StoreError.decryptionFailed
        }
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: payload.nonce)
        } catch {
            throw StoreError.decryptionFailed
        }
        let tag = Data(payload.ciphertext.suffix(Self.tagByteCount))
        let ciphertext = Data(payload.ciphertext.dropLast(Self.tagByteCount))
        guard let sealedBox = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag) else {
            throw StoreError.decryptionFailed
        }
        let aad = Self.aad(
            kind: kind,
            recordID: recordID,
            schemaVersion: schemaVersion,
            keyID: keyID
        )
        do {
            return try dekBox.withSymmetricKey { key in
                try AES.GCM.open(sealedBox, using: key, authenticating: aad)
            }
        } catch let error as VaultError where error == .vaultLocked {
            throw StoreError.vaultLocked
        } catch {
            throw StoreError.decryptionFailed
        }
    }

    /// Canonical AAD for format v1 (see type documentation).
    static func aad(
        kind: RecordKind,
        recordID: UUID,
        schemaVersion: Int,
        keyID: UUID
    ) -> Data {
        let components: [String] = [
            aadDomain,
            "v\(formatVersion)",
            kind.rawValue,
            recordID.uuidString,
            String(schemaVersion),
            keyID.uuidString,
        ]
        var aad = Data()
        for component in components {
            let bytes = [UInt8](component.utf8)
            var length = UInt32(bytes.count).bigEndian
            withUnsafeBytes(of: &length) { aad.append(contentsOf: $0) }
            aad.append(contentsOf: bytes)
        }
        return aad
    }
}
