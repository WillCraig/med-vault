// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Store invariants (SPEC §3, decided).
///
/// SwiftData is a transactional container holding ciphertext only:
/// every row is an individually AES-256-GCM-sealed record produced by
/// `RecordSealer` under the vault DEK. The store directory is
/// `NSFileProtectionComplete`, excluded from backup, and explicitly
/// `cloudKitDatabase: .none`.
enum StoreInfo {
    /// Whether the store persists ciphertext rather than plaintext.
    static let isCiphertextOnly = true

    /// Whether the store is local to this device (no sync of any kind).
    static let isOnDeviceOnly = true

    /// Store directory name under Application Support.
    static let storeDirectoryName = "VaultStore"

    /// Store file name inside the store directory.
    static let storeFileName = "MedVault.store"

    /// Data Protection class applied to the store directory/file
    /// (defence-in-depth; per-record AES-256-GCM is the claim).
    static let dataProtectionClass: FileProtectionType = .complete

    /// Whether CloudKit sync is enabled for the store. Always false.
    static let cloudKitEnabled = false
}
