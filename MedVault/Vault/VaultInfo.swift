// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Vault module placeholder (Wave 1 scaffold).
///
/// Per SPEC this module will own the Secure Enclave-protected key
/// hierarchy: the data-encryption key (DEK) is wrapped by a key
/// protected by the Enclave, and key material lives in the Keychain
/// with `ThisDeviceOnly` accessibility so it can never be backed
/// up or migrated off this device. No key material exists yet in
/// this scaffold.
enum VaultInfo {
    /// Keychain accessibility class required for all key material.
    static let keychainAccessibility = "ThisDeviceOnly"

    /// Whether the wrapping key is generated in the Secure Enclave.
    static let usesSecureEnclave = true

    /// Whether key material may leave this device (backup/migration).
    static let keyMaterialStaysOnDevice = true
}
