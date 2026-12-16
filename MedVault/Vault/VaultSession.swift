// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import LocalAuthentication

/// Whether biometrics are enrolled/available right now, and whether a
/// device passcode is set (SPEC §2 creation-time facts).
protocol DevicePasscodeChecking {
    /// Passcode gate result, same vocabulary as the lock lifecycle.
    var passcodeAvailability: PasscodeAvailability { get }

    /// Whether `deviceOwnerAuthenticationWithBiometrics` can evaluate
    /// (biometrics enrolled and available). Decides the creation-time
    /// Enclave ACL and post-enrollment rotation (SPEC §2).
    var areBiometricsAvailable: Bool { get }
}

/// Production `DevicePasscodeChecking` backed by `LocalAuthentication`.
/// Mirrors `LocalAuthenticationDeviceAuthenticator`'s passcode logic:
/// `deviceOwnerAuthentication` only evaluates when a passcode is set.
final class LocalAuthenticationPasscodeChecker: DevicePasscodeChecking {
    var passcodeAvailability: PasscodeAvailability {
        let context = LAContext()
        var evaluationError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evaluationError) {
            return .passcodeSet
        }
        if let evaluationError,
           evaluationError.code == LAError.Code.passcodeNotSet.rawValue {
            return .passcodeNotSet
        }
        return .cannotDetermine
    }

    var areBiometricsAvailable: Bool {
        let context = LAContext()
        var evaluationError: NSError?
        return context.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &evaluationError)
    }
}

/// Key material the ciphertext store needs while unlocked (issue #3):
/// the DEK box plus the key ID bound into record AADs. Holding this
/// struct does not keep the DEK alive beyond the session's box — once
/// the session locks (box wiped), every use of the box throws.
struct VaultRecordKeyMaterial {
    let keyID: UUID
    let dekBox: DataEncryptionKeyBox
}

/// The vault session: owns the DEK lifecycle behind the lock boundary
/// (issues #1–#2, SPEC §1–§2).
///
/// - **Create** (first run only): refuses without a device passcode,
///   creates the Secure Enclave wrapping key (biometric policy when
///   biometrics are available, passcode-only otherwise), generates a
///   random 256-bit DEK, wraps and stores it. Any failure leaves no
///   partial vault: the just-created Enclave key is deleted again and
///   the raw DEK copy is wiped. Refuses to create over an existing
///   vault — never re-keys, never overwrites.
/// - **Unlock**: unwraps the DEK with the Enclave key. Any failure
///   leaves the session locked and the stored vault untouched.
/// - **Lock**: wipes the DEK box synchronously (idempotent).
/// - **Rotate**: after a successful unlock, if the wrapping key is
///   passcode-only but biometrics have since been enrolled, rotates
///   to the biometric policy while unlocked (SPEC §2): new Enclave
///   key, re-wrap, replace the stored record, delete the old key.
///   Best-effort — a rotation failure never fails the unlock; the
///   next unlock retries.
///
/// Failures are `VaultError` internally; the `VaultSessionUnlocking`
/// boundary maps them onto `VaultUnlockError` for the lock controller,
/// which never sees key material.
@MainActor
final class VaultSession: VaultSessionUnlocking {
    private let wrapper: DEKWrapping
    private let store: WrappedDEKStore
    private let passcodeChecker: DevicePasscodeChecking
    private let dekGenerator: DEKGenerating

    /// The DEK while unlocked; wiped on lock. Exposed internally so the
    /// ciphertext store (same module) can seal/open records.
    let dekBox = DataEncryptionKeyBox()

    private(set) var keyID: UUID?
    private(set) var wrappingPolicy: VaultKeyPolicy?
    private(set) var rotation = 0

    init(
        wrapper: DEKWrapping,
        store: WrappedDEKStore,
        passcodeChecker: DevicePasscodeChecking,
        dekGenerator: DEKGenerating
    ) {
        self.wrapper = wrapper
        self.store = store
        self.passcodeChecker = passcodeChecker
        self.dekGenerator = dekGenerator
    }

    /// Production wiring: Enclave wrapper + Keychain store + real
    /// passcode/biometric facts + CryptoKit DEK generation.
    static func makeProduction() -> VaultSession {
        VaultSession(
            wrapper: SecureEnclaveDEKWrapper(),
            store: KeychainWrappedDEKStore(),
            passcodeChecker: LocalAuthenticationPasscodeChecker(),
            dekGenerator: CryptoKitDEKGenerator()
        )
    }

    var isUnlocked: Bool {
        dekBox.isAvailable
    }

    /// Fail closed: an unreadable stored vault counts as provisioned,
    /// so creation is never offered over the top of it.
    var isProvisioned: Bool {
        do {
            return try store.load() != nil
        } catch {
            return true
        }
    }

    /// Key material for the ciphertext store. Throws
    /// `VaultError.vaultLocked` when locked.
    func recordKeyMaterial() throws -> VaultRecordKeyMaterial {
        guard dekBox.isAvailable, let keyID else {
            throw VaultError.vaultLocked
        }
        return VaultRecordKeyMaterial(keyID: keyID, dekBox: dekBox)
    }

    // MARK: - VaultSessionUnlocking

    func unlock() throws {
        do {
            try performUnlock(authenticationContext: nil)
        } catch let error as VaultError {
            throw Self.mapToUnlockError(error)
        } catch {
            throw VaultUnlockError.keyUnavailable
        }
    }

    func unlock(authenticationContext: LAContext?) throws {
        do {
            try performUnlock(authenticationContext: authenticationContext)
        } catch let error as VaultError {
            throw Self.mapToUnlockError(error)
        } catch {
            throw VaultUnlockError.keyUnavailable
        }
    }

    func createVault(authenticationContext: LAContext?) throws {
        do {
            try performCreateVault()
        } catch let error as VaultError {
            throw Self.mapToUnlockError(error)
        } catch {
            throw VaultUnlockError.keyUnavailable
        }
    }

    func lock() {
        dekBox.wipe()
    }

    // MARK: - Creation

    /// Creates and provisions the vault, leaving the session unlocked.
    /// Internal (throws `VaultError`) for direct testing; the boundary
    /// method above maps errors for the lock controller.
    func performCreateVault() throws {
        // Never overwrite or silently re-key an existing vault. An
        // unreadable stored vault also blocks creation (fail closed).
        if isProvisioned {
            throw VaultError.vaultAlreadyExists
        }

        // SPEC §2: vault creation is refused without a device passcode.
        // `.cannotDetermine` fails closed exactly like `passcodeNotSet`.
        guard passcodeChecker.passcodeAvailability == .passcodeSet else {
            throw VaultError.passcodeNotSet
        }

        let policy: VaultKeyPolicy = passcodeChecker.areBiometricsAvailable
            ? .biometricCurrentSetOrDevicePasscode
            : .devicePasscodeOnly
        let newKeyID = UUID()
        let tag = VaultKeyPolicy.enclaveKeyTag(keyID: newKeyID, rotation: 0)

        try wrapper.createKey(tag: tag, policy: policy)

        var rawDEK = dekGenerator.generateDEK()
        defer { DataEncryptionKeyBox.wipe(&rawDEK) }

        // From here on, any failure must delete the just-created
        // Enclave key so no orphan key/wrapped-DEK mismatch remains.
        let wrapped: Data
        do {
            guard rawDEK.count == DataEncryptionKeyBox.keyByteCount else {
                throw VaultError.invalidDEKLength
            }
            wrapped = try wrapper.wrapDEK(rawDEK, tag: tag)
        } catch {
            try? wrapper.deleteKey(tag: tag)
            throw error
        }

        let stored = StoredWrappedDEK(
            version: 1,
            keyID: newKeyID,
            rotation: 0,
            wrappingPolicy: policy,
            keyTag: tag,
            wrappedDEK: wrapped
        )
        do {
            try store.save(stored, overwrite: false)
        } catch {
            try? wrapper.deleteKey(tag: tag)
            throw error
        }

        try dekBox.store(rawDEK)
        keyID = newKeyID
        wrappingPolicy = policy
        rotation = 0
    }

    // MARK: - Unlock / lock

    /// Unwraps the DEK into the box. On any failure the session stays
    /// locked and the stored vault is untouched.
    func performUnlock(authenticationContext: LAContext?) throws {
        guard let stored = try store.load() else {
            throw VaultError.vaultNotCreated
        }
        var rawDEK = try wrapper.unwrapDEK(
            stored.wrappedDEK,
            tag: stored.keyTag,
            authenticationContext: authenticationContext
        )
        defer { DataEncryptionKeyBox.wipe(&rawDEK) }

        guard rawDEK.count == DataEncryptionKeyBox.keyByteCount else {
            throw VaultError.invalidDEKLength
        }
        try dekBox.store(rawDEK)
        keyID = stored.keyID
        wrappingPolicy = stored.wrappingPolicy
        rotation = stored.rotation

        // SPEC §2: rotate after biometric enrollment, while unlocked.
        // Best-effort: the DEK is already usable under the old key.
        _ = try? rotateToBiometricPolicyIfNeeded()
    }

    /// Rotates a passcode-only wrapping key to the biometric policy
    /// when biometrics have become available. Returns whether a
    /// rotation happened. Key ID (hence every record's AAD) and the
    /// DEK itself are unchanged; only the wrapping changes.
    @discardableResult
    func rotateToBiometricPolicyIfNeeded() throws -> Bool {
        guard dekBox.isAvailable,
              wrappingPolicy == .devicePasscodeOnly,
              passcodeChecker.areBiometricsAvailable,
              let keyID
        else {
            return false
        }
        guard let stored = try store.load() else {
            throw VaultError.vaultNotCreated
        }

        let newRotation = rotation + 1
        let newTag = VaultKeyPolicy.enclaveKeyTag(keyID: keyID, rotation: newRotation)

        try wrapper.createKey(tag: newTag, policy: .biometricCurrentSetOrDevicePasscode)

        var rawDEK = try dekBox.rawCopy()
        defer { DataEncryptionKeyBox.wipe(&rawDEK) }

        let wrapped: Data
        do {
            wrapped = try wrapper.wrapDEK(rawDEK, tag: newTag)
        } catch {
            try? wrapper.deleteKey(tag: newTag)
            throw error
        }

        var updated = stored
        updated.rotation = newRotation
        updated.wrappingPolicy = .biometricCurrentSetOrDevicePasscode
        updated.keyTag = newTag
        updated.wrappedDEK = wrapped
        do {
            try store.save(updated, overwrite: true)
        } catch {
            try? wrapper.deleteKey(tag: newTag)
            throw error
        }

        try? wrapper.deleteKey(tag: stored.keyTag)
        wrappingPolicy = .biometricCurrentSetOrDevicePasscode
        rotation = newRotation
        return true
    }

    // MARK: - Error mapping

    static func mapToUnlockError(_ error: VaultError) -> VaultUnlockError {
        switch error {
        case .passcodeNotSet:
            return .passcodeNotSet
        case .vaultAlreadyExists, .enclaveKeyAlreadyExists:
            return .alreadyProvisioned
        case .vaultNotCreated:
            return .vaultNotProvisioned
        case .enclaveUnavailable, .keyInvalidatedOrMissing, .vaultLocked:
            return .keyUnavailable
        case .authenticationFailed:
            return .authenticationFailed
        case .decryptionFailed, .invalidDEKLength:
            return .decryptionFailed
        case .keychainFailed:
            return .corruptStore
        }
    }
}
