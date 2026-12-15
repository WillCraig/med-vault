// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import LocalAuthentication

/// Wraps and unwraps the random 256-bit data-encryption key (DEK)
/// with a non-exportable Secure Enclave P-256 key (SPEC §2).
///
/// Also the wrapping abstraction behind which ML-KEM migration is
/// deferred to v1.1 (SPEC §2). Production code uses only
/// `SecureEnclaveDEKWrapper`; hand-written fakes implementing this
/// protocol exist solely in test targets (SPEC §11) and are never
/// linked into the shipped app as a fallback.
protocol DEKWrapping: AnyObject {
    /// Creates a permanent Secure Enclave key for `tag` under
    /// `policy`. Throws `VaultError.enclaveUnavailable` when no
    /// Secure Enclave is present — never falls back to a software key.
    func createKey(tag: String, policy: VaultKeyPolicy) throws

    /// Whether a key for `tag` currently exists.
    func keyExists(tag: String) -> Bool

    /// Deletes the key for `tag` (used after a successful rotation;
    /// never used to silently re-key over an existing vault).
    func deleteKey(tag: String) throws

    /// ECIES-encrypts `dek` under the public half of the key for
    /// `tag`. The private key never leaves the Secure Enclave.
    func wrapDEK(_ dek: Data, tag: String) throws -> Data

    /// ECIES-decrypts `wrappedDEK` with the private key for `tag`.
    /// `authenticationContext` is the already-evaluated
    /// `deviceOwnerAuthentication` context from the unlock gate;
    /// when nil, the system applies the key's ACL prompt.
    func unwrapDEK(
        _ wrappedDEK: Data,
        tag: String,
        authenticationContext: LAContext?
    ) throws -> Data
}
