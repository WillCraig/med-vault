// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// The persisted form of a vault: everything needed to unwrap the DEK
/// later, and nothing else. `wrappedDEK` is ECIES ciphertext under the
/// Secure Enclave key — it is not secret, but it is still stored in the
/// Keychain with `WhenPasscodeSetThisDeviceOnly` so it is deleted with
/// the passcode and can never be backed up or migrated (SPEC §2–§3).
struct StoredWrappedDEK: Codable, Equatable {
    /// Format version of this record (rotation-proofing/downgrade checks
    /// bind to the key ID + rotation inside the session/store AADs).
    var version: Int
    /// Identifier of the DEK epoch. Bound into every record's AAD
    /// (SPEC §3); unchanged across wrapping-key rotations.
    var keyID: UUID
    /// Wrapping-key rotation generation (0 at creation, +1 per rotation).
    var rotation: Int
    /// ACL policy the current wrapping key was created with.
    var wrappingPolicy: VaultKeyPolicy
    /// Keychain application tag of the current wrapping key.
    var keyTag: String
    /// ECIES-wrapped DEK bytes.
    var wrappedDEK: Data
}

/// Persistence for `StoredWrappedDEK`. Production is Keychain-backed;
/// tests use an in-memory fake (SPEC §11).
protocol WrappedDEKStore {
    /// The stored vault, or `nil` when none exists. Throws
    /// `VaultError.decryptionFailed` when stored data is corrupt and
    /// `VaultError.keychainFailed` on Keychain errors — callers must
    /// fail closed, never treat corrupt as absent (that would offer
    /// creation over an existing vault).
    func load() throws -> StoredWrappedDEK?

    /// Stores `stored`. With `overwrite == false`, throws
    /// `VaultError.vaultAlreadyExists` when a vault is already stored.
    func save(_ stored: StoredWrappedDEK, overwrite: Bool) throws
}

/// Keychain-backed `WrappedDEKStore` (generic password item,
/// `WhenPasscodeSetThisDeviceOnly`, non-synchronizable).
final class KeychainWrappedDEKStore: WrappedDEKStore {
    static let service = "com.willcraig.medvault.vault"
    static let account = "wrapped-dek"

    private let service: String
    private let account: String

    init(
        service: String = KeychainWrappedDEKStore.service,
        account: String = KeychainWrappedDEKStore.account
    ) {
        self.service = service
        self.account = account
    }

    func load() throws -> StoredWrappedDEK? {
        var query = baseQuery()
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let data = result as? Data,
                  let stored = try? JSONDecoder().decode(StoredWrappedDEK.self, from: data)
            else {
                // Present but unreadable: fail closed as corrupt —
                // never report "absent" over an existing vault.
                throw VaultError.decryptionFailed
            }
            return stored
        case errSecItemNotFound:
            return nil
        default:
            throw VaultError.keychainFailed
        }
    }

    func save(_ stored: StoredWrappedDEK, overwrite: Bool) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = []
        // Encoding our own Codable struct cannot fail in practice; if
        // it ever did, there is nothing safe to persist.
        guard let data = try? encoder.encode(stored) else {
            throw VaultError.keychainFailed
        }

        if overwrite {
            let attributes: [String: Any] = [
                kSecValueData as String: data,
                kSecAttrAccessible as String: VaultKeyPolicy.keychainAccessibility,
            ]
            let status = SecItemUpdate(baseQuery() as CFDictionary, attributes as CFDictionary)
            switch status {
            case errSecSuccess:
                return
            case errSecItemNotFound:
                // Rotation raced a deletion: fall through to add only
                // when the caller allows overwrite of an absent vault
                // is still an add of the new wrapped DEK under the
                // same key ID — safe, but report failure instead so
                // the session keeps the old key in sync.
                throw VaultError.keychainFailed
            default:
                throw VaultError.keychainFailed
            }
        }

        var addQuery = baseQuery()
        addQuery[kSecValueData as String] = data
        addQuery[kSecAttrAccessible as String] = VaultKeyPolicy.keychainAccessibility
        addQuery[kSecAttrSynchronizable as String] = false
        let status = SecItemAdd(addQuery as CFDictionary, nil)
        switch status {
        case errSecSuccess:
            return
        case errSecDuplicateItem:
            throw VaultError.vaultAlreadyExists
        default:
            throw VaultError.keychainFailed
        }
    }

    private func baseQuery() -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
            kSecAttrSynchronizable as String: false,
        ]
    }
}
