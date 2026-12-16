// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import LocalAuthentication
import XCTest

@testable import MedVault

/// Security regression pins for vault key management (issue #2, SPEC §1–§2):
/// creation is refused without a passcode and leaves nothing behind, the
/// production session fails closed where no Secure Enclave exists, lock
/// wipes the DEK, and a failed unlock never re-keys or overwrites the
/// stored vault.

// MARK: - Minimal fakes (this target cannot see MedVaultTests fakes)

private final class SecFakeWrapper: DEKWrapping {
    private(set) var policiesByTag: [String: VaultKeyPolicy] = [:]
    private(set) var createCallCount = 0
    var unwrapError: VaultError?

    func createKey(tag: String, policy: VaultKeyPolicy) throws {
        createCallCount += 1
        if policiesByTag[tag] != nil { throw VaultError.enclaveKeyAlreadyExists }
        policiesByTag[tag] = policy
    }

    func keyExists(tag: String) -> Bool { policiesByTag[tag] != nil }

    func deleteKey(tag: String) throws { policiesByTag[tag] = nil }

    func wrapDEK(_ dek: Data, tag: String) throws -> Data {
        guard policiesByTag[tag] != nil else { throw VaultError.keyInvalidatedOrMissing }
        return Data([0xA5]) + dek
    }

    func unwrapDEK(_ wrappedDEK: Data, tag: String, authenticationContext: LAContext?) throws -> Data {
        if let unwrapError { throw unwrapError }
        guard policiesByTag[tag] != nil, wrappedDEK.first == 0xA5 else {
            throw VaultError.keyInvalidatedOrMissing
        }
        return Data(wrappedDEK.dropFirst())
    }
}

private final class SecMemoryStore: WrappedDEKStore {
    var stored: StoredWrappedDEK?

    func load() throws -> StoredWrappedDEK? { stored }

    func save(_ stored: StoredWrappedDEK, overwrite: Bool) throws {
        if !overwrite, self.stored != nil { throw VaultError.vaultAlreadyExists }
        self.stored = stored
    }
}

private final class SecPasscodeChecker: DevicePasscodeChecking {
    var availability: PasscodeAvailability = .passcodeSet
    var passcodeAvailability: PasscodeAvailability { availability }
    var areBiometricsAvailable: Bool { true }
}

private struct SecFixedGenerator: DEKGenerating {
    func generateDEK() -> Data { Data((0..<32).map { UInt8($0 * 3 + 2) }) }
}

// MARK: - Pins

@MainActor
final class VaultSessionSecurityTests: XCTestCase {
    private func makeSession(
        checker: SecPasscodeChecker = SecPasscodeChecker()
    ) -> (session: VaultSession, wrapper: SecFakeWrapper, store: SecMemoryStore) {
        let wrapper = SecFakeWrapper()
        let store = SecMemoryStore()
        let session = VaultSession(
            wrapper: wrapper,
            store: store,
            passcodeChecker: checker,
            dekGenerator: SecFixedGenerator()
        )
        return (session, wrapper, store)
    }

    func testPasscodeRefusalCreatesNoKeyAndNoVault() {
        let checker = SecPasscodeChecker()
        checker.availability = .passcodeNotSet
        let (session, wrapper, store) = makeSession(checker: checker)

        XCTAssertThrowsError(try session.createVault(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultUnlockError, .passcodeNotSet)
        }
        XCTAssertEqual(wrapper.createCallCount, 0)
        XCTAssertNil(store.stored)
        XCTAssertFalse(session.isProvisioned)
        XCTAssertFalse(session.isUnlocked)
    }

    func testLockWipesDEKAndFailedUnlockNeverRekeys() throws {
        let (session, wrapper, store) = makeSession()
        try session.performCreateVault()
        XCTAssertTrue(session.isUnlocked)
        XCTAssertNoThrow(try session.recordKeyMaterial())

        let storedBefore = store.stored
        let createCallsAfterCreate = wrapper.createCallCount

        session.lock()
        XCTAssertFalse(session.isUnlocked)
        XCTAssertThrowsError(try session.dekBox.withSymmetricKey { _ in }) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }
        XCTAssertThrowsError(try session.recordKeyMaterial()) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }

        wrapper.unwrapError = .decryptionFailed
        XCTAssertThrowsError(try session.performUnlock(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultError, .decryptionFailed)
        }
        // Never re-key, never overwrite (SPEC §1).
        XCTAssertEqual(store.stored, storedBefore)
        XCTAssertEqual(wrapper.createCallCount, createCallsAfterCreate)
        XCTAssertFalse(session.isUnlocked)
    }

    func testSecondCreateNeverOverwrites() throws {
        let (session, wrapper, store) = makeSession()
        try session.performCreateVault()
        let before = store.stored
        let createCalls = wrapper.createCallCount

        XCTAssertThrowsError(try session.createVault(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultUnlockError, .alreadyProvisioned)
        }
        XCTAssertEqual(store.stored, before)
        XCTAssertEqual(wrapper.createCallCount, createCalls)
    }

    /// Production wiring on the simulator must fail closed.
    ///
    /// Two environment facts shape the specific error: simulators have
    /// no Secure Enclave, and the unsigned simulator host used by CI
    /// (`CODE_SIGNING_ALLOWED=NO`) has no keychain-access-groups
    /// entitlement, so `SecItemCopyMatching` fails with
    /// `errSecMissingEntitlement` (-34018, observed) — the session
    /// treats an unreadable vault store as provisioned rather than
    /// offering creation over it. The invariant pinned here is the
    /// security one: with production wiring, creation and unlock both
    /// throw and the session never becomes unlocked (no software-key
    /// or plaintext fallback). Precise error cases per path are pinned
    /// by the fake-based tests above; signed-device behavior is the
    /// hardware spike (issue #1).
    func testProductionSessionFailsClosedWithoutEnclave() throws {
        #if targetEnvironment(simulator)
        let session = VaultSession.makeProduction()
        XCTAssertFalse(session.isUnlocked)

        XCTAssertThrowsError(try session.createVault(authenticationContext: nil)) { error in
            XCTAssertTrue(
                error is VaultUnlockError,
                "expected a VaultUnlockError, got \(String(describing: error))"
            )
        }
        XCTAssertFalse(session.isUnlocked)

        XCTAssertThrowsError(try session.unlock(authenticationContext: nil)) { error in
            XCTAssertTrue(
                error is VaultUnlockError,
                "expected a VaultUnlockError, got \(String(describing: error))"
            )
        }
        XCTAssertFalse(session.isUnlocked)
        #else
        throw XCTSkip("Simulator fail-closed assertion does not apply on Enclave hardware.")
        #endif
    }
}
