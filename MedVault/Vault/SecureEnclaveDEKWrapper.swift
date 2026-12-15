// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import LocalAuthentication
import Security

/// Production `DEKWrapping` backed by the Secure Enclave (SPEC §2).
///
/// Creates a permanent, non-exportable EC P-256 key in the Secure
/// Enclave under the decided ACL and ECIES-wraps a random 256-bit
/// DEK with `eciesEncryptionStandardX963SHA256AESGCM`. The cofactor
/// variant is the documented fallback only if the real-hardware
/// spike shows the standard variant failing (SPEC §2); it is not
/// selected here.
///
/// Fail-closed everywhere: when the Enclave is unavailable (for
/// example in the simulator) creation throws
/// `VaultError.enclaveUnavailable` and no key, wrapped DEK, or
/// software fallback is ever produced.
final class SecureEnclaveDEKWrapper: DEKWrapping {
    /// ECIES variant decided in SPEC §2 (standard X9.63, SHA-256,
    /// AES-GCM). Hardware verification is tracked by Issue #1.
    static let encryptionAlgorithm: SecKeyAlgorithm =
        .eciesEncryptionStandardX963SHA256AESGCM

    func createKey(tag: String, policy: VaultKeyPolicy) throws {
        if keyExists(tag: tag) {
            throw VaultError.enclaveKeyAlreadyExists
        }

        var accessControlError: Unmanaged<CFError>?
        guard let accessControl = SecAccessControlCreateWithFlags(
            nil,
            VaultKeyPolicy.keychainAccessibility as CFString,
            policy.accessControlFlags,
            &accessControlError
        ) else {
            throw VaultError.enclaveUnavailable
        }

        let privateKeyAttributes: [String: Any] = [
            kSecAttrIsPermanent as String: true,
            kSecAttrApplicationTag as String: Self.applicationTag(for: tag),
            kSecAttrAccessControl as String: accessControl,
        ]
        let parameters: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrKeySizeInBits as String: 256,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
            kSecPrivateKeyAttrs as String: privateKeyAttributes,
        ]

        var createError: Unmanaged<CFError>?
        guard SecKeyCreateRandomKey(parameters as CFDictionary, &createError) != nil else {
            // No Secure Enclave (simulator / unsupported hardware) or
            // creation refused. Never substitute a software key.
            throw VaultError.enclaveUnavailable
        }
    }

    func keyExists(tag: String) -> Bool {
        var query = baseKeyQuery(tag: tag)
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        return SecItemCopyMatching(query as CFDictionary, nil) == errSecSuccess
    }

    func deleteKey(tag: String) throws {
        let status = SecItemDelete(baseKeyQuery(tag: tag) as CFDictionary)
        switch status {
        case errSecSuccess, errSecItemNotFound:
            return
        default:
            throw VaultError.keychainFailed
        }
    }

    func wrapDEK(_ dek: Data, tag: String) throws -> Data {
        let privateKey = try fetchKeyReference(tag: tag, authenticationContext: nil)
        guard let publicKey = SecKeyCopyPublicKey(privateKey) else {
            throw VaultError.keyInvalidatedOrMissing
        }
        var encryptError: Unmanaged<CFError>?
        guard let wrapped = SecKeyCreateEncryptedData(
            publicKey,
            Self.encryptionAlgorithm,
            dek as CFData,
            &encryptError
        ) else {
            throw VaultError.decryptionFailed
        }
        return wrapped as Data
    }

    func unwrapDEK(
        _ wrappedDEK: Data,
        tag: String,
        authenticationContext: LAContext?
    ) throws -> Data {
        let privateKey = try fetchKeyReference(
            tag: tag,
            authenticationContext: authenticationContext
        )
        var decryptError: Unmanaged<CFError>?
        guard let dek = SecKeyCreateDecryptedData(
            privateKey,
            Self.encryptionAlgorithm,
            wrappedDEK as CFData,
            &decryptError
        ) else {
            throw Self.mapDecryptError(decryptError?.takeRetainedValue())
        }
        return dek as Data
    }

    // MARK: - Internals

    static func applicationTag(for tag: String) -> Data {
        Data(tag.utf8)
    }

    private func baseKeyQuery(tag: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassKey,
            kSecAttrApplicationTag as String: Self.applicationTag(for: tag),
            kSecAttrKeyType as String: kSecAttrKeyTypeECSECPrimeRandom,
            kSecAttrTokenID as String: kSecAttrTokenIDSecureEnclave,
        ]
    }

    private func fetchKeyReference(tag: String, authenticationContext: LAContext?) throws -> SecKey {
        // A missing/invalidated key is the common failure (biometric
        // re-enrollment, passcode removal, simulator); report it
        // uniformly instead of leaking backend-specific statuses.
        guard keyExists(tag: tag) else {
            throw VaultError.keyInvalidatedOrMissing
        }
        var query = baseKeyQuery(tag: tag)
        query[kSecReturnRef as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        if let authenticationContext {
            // The unlock gate already evaluated this context; fail
            // instead of prompting a second time for the same use.
            authenticationContext.interactionNotAllowed = true
            query[kSecUseAuthenticationContext as String] = authenticationContext
        }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess:
            guard let result, CFGetTypeID(result) == SecKeyGetTypeID() else {
                throw VaultError.keyInvalidatedOrMissing
            }
            return result as! SecKey
        case errSecItemNotFound:
            throw VaultError.keyInvalidatedOrMissing
        case errSecAuthFailed, errSecUserCanceled:
            throw VaultError.authenticationFailed
        default:
            throw VaultError.keychainFailed
        }
    }

    private static func mapDecryptError(_ error: CFError?) -> VaultError {
        let code = error.map { CFErrorGetCode($0) } ?? 0
        // errSecAuthFailed (-25293) and errSecUserCanceled (-128)
        // surface as authentication failures; everything else is an
        // indistinguishable decryption failure.
        if code == errSecAuthFailed || code == errSecUserCanceled {
            return .authenticationFailed
        }
        return .decryptionFailed
    }
}
