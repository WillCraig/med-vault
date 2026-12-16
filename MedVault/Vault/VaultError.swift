// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Errors surfaced by vault key management (SPEC §1–§2).
///
/// Every case fails closed: the vault stays locked, an existing
/// vault is never overwritten or silently re-keyed, and no fallback
/// key material is ever created in response to an error.
enum VaultError: Error, Equatable {
    /// Vault creation was refused because the device has no passcode.
    case passcodeNotSet
    /// A vault already exists; creation must never overwrite it.
    case vaultAlreadyExists
    /// No wrapped DEK is stored (no vault was ever created, or the
    /// `WhenPasscodeSetThisDeviceOnly` items were deleted with the
    /// passcode — permanent loss, disclosed before vault creation).
    case vaultNotCreated
    /// The Secure Enclave could not create a key (e.g. simulator, or
    /// hardware without an Enclave). There is no software fallback.
    case enclaveUnavailable
    /// An Enclave key already exists for the requested tag.
    case enclaveKeyAlreadyExists
    /// The Enclave key referenced by a stored wrapped DEK is missing
    /// or invalidated (e.g. a new biometric was enrolled under
    /// `.biometryCurrentSet`). Fail closed; never re-key.
    case keyInvalidatedOrMissing
    /// Device-owner authentication failed or was cancelled.
    case authenticationFailed
    /// Unwrapping the DEK failed integrity/authentication checks.
    case decryptionFailed
    /// The vault is locked, so no DEK is available.
    case vaultLocked
    /// A Keychain operation failed for a non-authentication reason.
    case keychainFailed
    /// Unwrapped material was not a 256-bit DEK.
    case invalidDEKLength
}

extension VaultError {
    /// Plain-language message suitable for display in the lock gate.
    /// Never includes key material, tags, or underlying OS errors.
    var userMessage: String {
        switch self {
        case .passcodeNotSet:
            return "Set a device passcode to create your vault. Your passcode protects all of your keys: removing it later permanently deletes your vault, and there is no recovery."
        case .vaultAlreadyExists:
            return "This device already has a vault. For your safety, it cannot be overwritten."
        case .vaultNotCreated:
            return "No vault exists on this device yet."
        case .enclaveUnavailable:
            return "This device's Secure Enclave is unavailable, so a vault cannot be created here. MedVault never falls back to a software key."
        case .enclaveKeyAlreadyExists:
            return "A vault key already exists on this device. Nothing was changed."
        case .keyInvalidatedOrMissing:
            return "Your vault key is no longer available on this device. Your encrypted data cannot be unlocked here, and nothing was overwritten."
        case .authenticationFailed:
            return "Unlock was not completed. Your vault is still locked."
        case .decryptionFailed:
            return "Your vault could not be unlocked because its key did not verify. Nothing was changed."
        case .vaultLocked:
            return "Your vault is locked."
        case .keychainFailed:
            return "The device keychain could not be reached. Your vault is still locked and nothing was changed."
        case .invalidDEKLength:
            return "Your vault key did not verify. Nothing was changed."
        }
    }
}
