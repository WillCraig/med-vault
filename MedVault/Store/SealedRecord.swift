// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import SwiftData

/// One row of the ciphertext-only SwiftData container (SPEC §3).
///
/// Holds **only**: the random record UUID, the kind/schema/key-ID
/// metadata bound into the AAD, the nonce, and the AES-256-GCM
/// ciphertext (with tag). There are deliberately no name/title/notes
/// columns — medication names are PHI and must never sit in plaintext
/// SQLite/WAL/journal files. Record content exists solely inside
/// `ciphertext`, sealed by `RecordSealer` with the vault DEK.
@Model
final class SealedRecord {
    /// Random record identity; bound into the AAD (anti-transplant).
    @Attribute(.unique) var recordID: UUID
    /// `RecordKind.rawValue`; bound into the AAD.
    var kindRaw: String
    /// Payload schema version; bound into the AAD (anti-downgrade).
    var schemaVersion: Int
    /// DEK epoch that sealed this record; bound into the AAD.
    var keyID: UUID
    /// 96-bit GCM nonce, fresh per encryption.
    var nonce: Data
    /// AES-256-GCM ciphertext with the 16-byte tag appended.
    var ciphertext: Data

    init(
        recordID: UUID,
        kindRaw: String,
        schemaVersion: Int,
        keyID: UUID,
        nonce: Data,
        ciphertext: Data
    ) {
        self.recordID = recordID
        self.kindRaw = kindRaw
        self.schemaVersion = schemaVersion
        self.keyID = keyID
        self.nonce = nonce
        self.ciphertext = ciphertext
    }
}
