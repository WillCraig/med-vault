// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import LocalAuthentication

/// Failures the vault (crypto/storage) layer can report when unlocking.
///
/// Mirrors SPEC §1's fail-closed list: AES-GCM tag failure, missing or
/// invalidated Enclave key, corrupt store. Any of these must leave the app
/// locked in a recoverable error state — never a plaintext fallback and
/// never a silent re-key (SPEC §1, §2).
enum VaultUnlockError: Error, Equatable {
    /// No vault has been provisioned on this device yet.
    case vaultNotProvisioned
    /// A vault already exists. Creation must never overwrite it (SPEC §1).
    case alreadyProvisioned
    /// No device passcode is set; vault creation is refused (SPEC §2).
    case passcodeNotSet
    /// The Secure Enclave wrapping key is missing/invalidated (e.g. a new
    /// biometric was enrolled under `.biometryCurrentSet`, or the device
    /// passcode was removed, SPEC §2).
    case keyUnavailable
    /// Authentication required by the Enclave key ACL did not succeed.
    case authenticationFailed
    /// AES-256-GCM tag verification failed while unwrapping/decrypting.
    case decryptionFailed
    /// The store exists but cannot be opened/read. The original vault file
    /// must be preserved — never overwritten with an empty one (SPEC §1).
    case corruptStore
}

/// The vault session boundary the lock lifecycle depends on (SPEC §2).
///
/// This protocol is the interface the crypto/storage layer implements:
/// `unlock()` unwraps the DEK with the Secure Enclave P-256 key and opens
/// the ciphertext store; `lock()` synchronously drops the DEK reference
/// and every plaintext cache. A failed unlock can never re-key or
/// overwrite an existing vault from this layer: `createVault` is
/// reachable only while `isProvisioned` is false, and the concrete
/// session refuses to create over an existing vault regardless of caller.
///
/// The Enclave/Keychain implementation is `VaultSession` (issue #2),
/// which is what production wiring uses. `UnprovisionedVaultUnlocker`
/// remains only as the fail-closed stand-in for tests/previews that
/// have no vault session.
protocol VaultSessionUnlocking: AnyObject {
    /// Whether a vault (wrapped DEK) exists on this device. When the
    /// stored vault cannot be read, conformers must answer `true`
    /// (fail closed: never offer creation over an unreadable vault).
    var isProvisioned: Bool { get }

    /// Authenticates the vault session after `deviceOwnerAuthentication`
    /// succeeded. Throws `VaultUnlockError` on any failure.
    func unlock() throws

    /// As `unlock()`, carrying the just-evaluated
    /// `deviceOwnerAuthentication` context so the Enclave unwrap can
    /// satisfy the key ACL without a second system prompt.
    func unlock(authenticationContext: LAContext?) throws

    /// Creates the vault (Enclave key + random DEK, wrapped and stored)
    /// and leaves the session unlocked. Must throw
    /// `VaultUnlockError.alreadyProvisioned` when a vault already
    /// exists — never overwrite or silently re-key (SPEC §1, §2).
    /// Throws `VaultUnlockError.passcodeNotSet` when no device passcode
    /// is set (SPEC §2).
    func createVault(authenticationContext: LAContext?) throws

    /// Synchronously drops the DEK and all plaintext caches. Must be safe
    /// to call when already locked (idempotent) and must not block on
    /// asynchronous work — it runs on the lock path.
    func lock()
}

extension VaultSessionUnlocking {
    /// Default: not provisioned. Test fakes and the unprovisioned
    /// stand-in keep this behavior; `VaultSession` overrides it.
    var isProvisioned: Bool {
        false
    }

    /// Default: context-free unlock. The lock controller calls the
    /// context variant; conformers that only implement `unlock()` keep
    /// working unchanged.
    func unlock(authenticationContext: LAContext?) throws {
        try unlock()
    }

    /// Default: fail closed. There is no create operation to fall back
    /// to; `VaultSession` overrides it with the real creation flow.
    func createVault(authenticationContext: LAContext?) throws {
        throw VaultUnlockError.vaultNotProvisioned
    }
}

/// Fail-closed stand-in used where no Enclave-backed vault session
/// exists (tests/previews).
///
/// This type refuses every unlock rather than inventing a
/// software-key or plaintext fallback, which SPEC §1 forbids on
/// physical hardware. Production wiring uses `VaultSession`; do not
/// add a bypass path here.
final class UnprovisionedVaultUnlocker: VaultSessionUnlocking {
    func unlock() throws {
        throw VaultUnlockError.vaultNotProvisioned
    }

    func lock() {
        // No key material or plaintext exists to drop.
    }
}
