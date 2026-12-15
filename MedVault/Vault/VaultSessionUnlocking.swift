// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Failures the vault (crypto/storage) layer can report when unlocking.
///
/// Mirrors SPEC §1's fail-closed list: AES-GCM tag failure, missing or
/// invalidated Enclave key, corrupt store. Any of these must leave the app
/// locked in a recoverable error state — never a plaintext fallback and
/// never a silent re-key (SPEC §1, §2).
enum VaultUnlockError: Error, Equatable {
    /// No vault has been provisioned on this device yet.
    case vaultNotProvisioned
    /// The Secure Enclave wrapping key is missing/invalidated (e.g. a new
    /// biometric was enrolled under `.biometryCurrentSet`, or the device
    /// passcode was removed, SPEC §2).
    case keyUnavailable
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
/// and every plaintext cache. The lock controller never sees key material
/// and offers no "create vault" operation, so a failed unlock can never
/// re-key or overwrite an existing vault from this layer.
///
/// The concrete Enclave/keychain implementation is owned by the
/// vault-key-management work (issues #1–#3, parallel thread); it is *not*
/// implemented here. Until it lands, production wiring uses
/// `UnprovisionedVaultUnlocker`, which fails closed.
protocol VaultSessionUnlocking: AnyObject {
    /// Authenticates the vault session after `deviceOwnerAuthentication`
    /// succeeded. Throws `VaultUnlockError` on any failure.
    func unlock() throws

    /// Synchronously drops the DEK and all plaintext caches. Must be safe
    /// to call when already locked (idempotent) and must not block on
    /// asynchronous work — it runs on the lock path.
    func lock()
}

/// Fail-closed stand-in used until the Enclave-backed vault session lands.
///
/// There is no medication store on `main` yet (SPEC §3 lands with the
/// parallel crypto/storage thread), so there is nothing legitimate to
/// unlock. This type refuses every unlock rather than inventing a
/// software-key or plaintext fallback, which SPEC §1 forbids on physical
/// hardware. Replace it in production wiring once the vault session
/// exists; do not add a bypass path here.
final class UnprovisionedVaultUnlocker: VaultSessionUnlocking {
    func unlock() throws {
        throw VaultUnlockError.vaultNotProvisioned
    }

    func lock() {
        // No key material or plaintext exists to drop.
    }
}
