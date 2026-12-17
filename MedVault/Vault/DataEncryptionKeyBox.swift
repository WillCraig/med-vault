// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import Foundation

/// Holds the random 256-bit data-encryption key (DEK) while the vault
/// is unlocked, and nothing while it is locked (SPEC §2).
///
/// The DEK exists in memory only in an unlocked session (SPEC §1,
/// accepted residual risk). `wipe()` zeroes the stored bytes and drops
/// the reference, so locking destroys this box's copy; `CryptoKit`
/// may still hold ephemeral copies inside key objects created from
/// it, which is why callers should treat `withSymmetricKey` closures
/// as short-lived and never retain the `SymmetricKey`.
///
/// Confined to the main actor by its owners (`VaultSession` and the
/// ciphertext store are main-actor types), like the rest of the vault
/// session boundary.
final class DataEncryptionKeyBox {
    /// DEK size in bytes (256-bit, SPEC §2).
    static let keyByteCount = 32

    private var bytes: Data?

    var isAvailable: Bool {
        bytes != nil
    }

    /// Stores a copy of `dek`. Throws `VaultError.invalidDEKLength`
    /// unless `dek` is exactly 32 bytes; on failure any previously
    /// stored key is left untouched.
    func store(_ dek: Data) throws {
        guard dek.count == Self.keyByteCount else {
            throw VaultError.invalidDEKLength
        }
        wipe()
        bytes = dek
    }

    /// Runs `body` with a `SymmetricKey` built from the stored DEK.
    /// Throws `VaultError.vaultLocked` when no DEK is stored.
    func withSymmetricKey<T>(_ body: (SymmetricKey) throws -> T) throws -> T {
        guard let bytes else {
            throw VaultError.vaultLocked
        }
        return try body(SymmetricKey(data: bytes))
    }

    /// Returns a copy of the raw DEK bytes for the one legitimate
    /// caller that needs bytes rather than a `SymmetricKey`:
    /// ECIES-wrapping the DEK during creation/rotation. The caller
    /// owns the copy and must pass it to `wipe(_:)` when done.
    /// Throws `VaultError.vaultLocked` when locked.
    func rawCopy() throws -> Data {
        guard let bytes else {
            throw VaultError.vaultLocked
        }
        return bytes
    }

    /// Zeroes and drops the stored DEK. Idempotent.
    func wipe() {
        if var stored = bytes {
            Self.wipe(&stored)
        }
        bytes = nil
    }

    /// Best-effort zeroing of a caller-owned key copy.
    static func wipe(_ data: inout Data) {
        data.withUnsafeMutableBytes { buffer in
            guard let pointer = buffer.baseAddress else { return }
            pointer.initializeMemory(as: UInt8.self, repeating: 0, count: buffer.count)
        }
        data.removeAll(keepingCapacity: false)
    }
}

/// Generates fresh random DEKs. Production uses CryptoKit's
/// `SymmetricKey(size: .bits256)`; tests inject fixed bytes.
protocol DEKGenerating {
    func generateDEK() -> Data
}

/// Production DEK generator: 32 bytes from CryptoKit's secure RNG.
struct CryptoKitDEKGenerator: DEKGenerating {
    func generateDEK() -> Data {
        SymmetricKey(size: .bits256).withUnsafeBytes { Data($0) }
    }
}
