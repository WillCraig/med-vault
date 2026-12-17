// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import CryptoKit
import LocalAuthentication
import XCTest

@testable import MedVault

// MARK: - Hand-written fakes (SPEC §11)

/// Reversible tag-bound fake wrapping: wrapped bytes are tagged with a
/// hash of the key tag and XORed with the tag bytes, so unwrapping
/// under the wrong/missing tag fails like a real key mismatch.
final class FakeDEKWrapping: DEKWrapping {
    private(set) var policiesByTag: [String: VaultKeyPolicy] = [:]
    private(set) var createCallCount = 0
    private(set) var deletedTags: [String] = []
    private(set) var lastUnwrapContext: LAContext?

    var createError: VaultError?
    var wrapError: VaultError?
    var unwrapError: VaultError?

    func createKey(tag: String, policy: VaultKeyPolicy) throws {
        createCallCount += 1
        if let createError { throw createError }
        if policiesByTag[tag] != nil { throw VaultError.enclaveKeyAlreadyExists }
        policiesByTag[tag] = policy
    }

    func keyExists(tag: String) -> Bool {
        policiesByTag[tag] != nil
    }

    func deleteKey(tag: String) throws {
        deletedTags.append(tag)
        policiesByTag[tag] = nil
    }

    func wrapDEK(_ dek: Data, tag: String) throws -> Data {
        guard policiesByTag[tag] != nil else { throw VaultError.keyInvalidatedOrMissing }
        if let wrapError { throw wrapError }
        return Self.wrap(dek, tag: tag)
    }

    func unwrapDEK(_ wrappedDEK: Data, tag: String, authenticationContext: LAContext?) throws -> Data {
        lastUnwrapContext = authenticationContext
        if let unwrapError { throw unwrapError }
        guard policiesByTag[tag] != nil else { throw VaultError.keyInvalidatedOrMissing }
        guard let result = Self.unwrap(wrappedDEK, tag: tag) else {
            throw VaultError.decryptionFailed
        }
        return result
    }

    private static func tagHash(_ tag: String) -> UInt8 {
        tag.utf8.reduce(UInt8(0)) { $0 ^ $1 }
    }

    private static func xor(_ data: [UInt8], tag: String) -> [UInt8] {
        let tagBytes = [UInt8](tag.utf8)
        return data.enumerated().map { index, byte in byte ^ tagBytes[index % tagBytes.count] }
    }

    private static func wrap(_ dek: Data, tag: String) -> Data {
        Data([tagHash(tag)]) + Data(xor([UInt8](dek), tag: tag))
    }

    private static func unwrap(_ wrapped: Data, tag: String) -> Data? {
        guard wrapped.first == tagHash(tag), wrapped.count > 1 else { return nil }
        return Data(xor([UInt8](wrapped.dropFirst()), tag: tag))
    }
}

final class InMemoryWrappedDEKStore: WrappedDEKStore {
    var stored: StoredWrappedDEK?

    func load() throws -> StoredWrappedDEK? {
        stored
    }

    func save(_ stored: StoredWrappedDEK, overwrite: Bool) throws {
        if !overwrite, self.stored != nil {
            throw VaultError.vaultAlreadyExists
        }
        self.stored = stored
    }
}

final class StubPasscodeChecker: DevicePasscodeChecking {
    var availability: PasscodeAvailability = .passcodeSet
    var biometricsAvailable = true

    var passcodeAvailability: PasscodeAvailability { availability }
    var areBiometricsAvailable: Bool { biometricsAvailable }
}

struct FixedDEKGenerator: DEKGenerating {
    var dek: Data
    func generateDEK() -> Data { dek }
}

// MARK: - DataEncryptionKeyBox

final class DataEncryptionKeyBoxTests: XCTestCase {
    private let fixedDEK = Data((0..<32).map { UInt8($0 * 7 + 1) })

    func testStoreRejectsWrongLengthAndStaysLocked() {
        let box = DataEncryptionKeyBox()
        XCTAssertThrowsError(try box.store(Data(repeating: 0x01, count: 16))) { error in
            XCTAssertEqual(error as? VaultError, .invalidDEKLength)
        }
        XCTAssertFalse(box.isAvailable)
    }

    func testWithSymmetricKeyThrowsWhenLocked() {
        let box = DataEncryptionKeyBox()
        XCTAssertThrowsError(try box.withSymmetricKey { _ in }) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }
        XCTAssertThrowsError(try box.rawCopy()) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }
    }

    func testWipeDropsKeyAndStaticWipeZeroesCopy() throws {
        let box = DataEncryptionKeyBox()
        try box.store(fixedDEK)
        XCTAssertTrue(box.isAvailable)
        box.wipe()
        XCTAssertFalse(box.isAvailable)
        box.wipe() // idempotent

        var copy = Data([1, 2, 3])
        DataEncryptionKeyBox.wipe(&copy)
        XCTAssertTrue(copy.isEmpty)
    }
}

// MARK: - VaultSession

@MainActor
final class VaultSessionTests: XCTestCase {
    private let fixedDEK = Data((0..<32).map { UInt8($0 * 7 + 1) })

    private struct Fixture {
        let session: VaultSession
        let wrapper: FakeDEKWrapping
        let store: InMemoryWrappedDEKStore
        let checker: StubPasscodeChecker
    }

    private func makeFixture(
        passcode: PasscodeAvailability = .passcodeSet,
        biometrics: Bool = true
    ) -> Fixture {
        let wrapper = FakeDEKWrapping()
        let store = InMemoryWrappedDEKStore()
        let checker = StubPasscodeChecker()
        checker.availability = passcode
        checker.biometricsAvailable = biometrics
        let session = VaultSession(
            wrapper: wrapper,
            store: store,
            passcodeChecker: checker,
            dekGenerator: FixedDEKGenerator(dek: fixedDEK)
        )
        return Fixture(session: session, wrapper: wrapper, store: store, checker: checker)
    }

    private func storedDEK(_ session: VaultSession) throws -> Data {
        try session.dekBox.withSymmetricKey { key in
            key.withUnsafeBytes { Data($0) }
        }
    }

    // Creation

    func testCreateRefusedWithoutPasscodeLeavesNothing() throws {
        let fixture = makeFixture(passcode: .passcodeNotSet)
        XCTAssertThrowsError(try fixture.session.performCreateVault()) { error in
            XCTAssertEqual(error as? VaultError, .passcodeNotSet)
        }
        // Boundary mapping for the lock controller.
        XCTAssertThrowsError(try fixture.session.createVault(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultUnlockError, .passcodeNotSet)
        }
        XCTAssertEqual(fixture.wrapper.createCallCount, 0)
        XCTAssertNil(fixture.store.stored)
        XCTAssertFalse(fixture.session.isProvisioned)
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    func testCreateWithBiometricsUsesBiometricPolicy() throws {
        let fixture = makeFixture(biometrics: true)
        try fixture.session.performCreateVault()

        XCTAssertTrue(fixture.session.isUnlocked)
        XCTAssertTrue(fixture.session.isProvisioned)
        let stored = try XCTUnwrap(fixture.store.stored)
        XCTAssertEqual(stored.wrappingPolicy, .biometricCurrentSetOrDevicePasscode)
        XCTAssertEqual(stored.rotation, 0)
        XCTAssertEqual(fixture.wrapper.policiesByTag[stored.keyTag], .biometricCurrentSetOrDevicePasscode)
        // Stored blob is wrapped, never the raw DEK.
        XCTAssertNotEqual(stored.wrappedDEK, fixedDEK)
        XCTAssertEqual(try storedDEK(fixture.session), fixedDEK)
    }

    func testCreateWithoutBiometricsUsesPasscodeOnlyPolicy() throws {
        let fixture = makeFixture(biometrics: false)
        try fixture.session.performCreateVault()
        let stored = try XCTUnwrap(fixture.store.stored)
        XCTAssertEqual(stored.wrappingPolicy, .devicePasscodeOnly)
    }

    func testSecondCreateRefusedAndBlobUnchanged() throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()
        let before = fixture.store.stored
        let createCalls = fixture.wrapper.createCallCount

        XCTAssertThrowsError(try fixture.session.performCreateVault()) { error in
            XCTAssertEqual(error as? VaultError, .vaultAlreadyExists)
        }
        XCTAssertEqual(fixture.store.stored, before)
        XCTAssertEqual(fixture.wrapper.createCallCount, createCalls)
    }

    func testEnclaveUnavailableLeavesNoPartialVault() {
        let fixture = makeFixture()
        fixture.wrapper.createError = .enclaveUnavailable
        XCTAssertThrowsError(try fixture.session.performCreateVault()) { error in
            XCTAssertEqual(error as? VaultError, .enclaveUnavailable)
        }
        XCTAssertNil(fixture.store.stored)
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    func testWrapFailureDeletesOrphanEnclaveKey() {
        let fixture = makeFixture()
        fixture.wrapper.wrapError = .keychainFailed
        XCTAssertThrowsError(try fixture.session.performCreateVault()) { error in
            XCTAssertEqual(error as? VaultError, .keychainFailed)
        }
        XCTAssertNil(fixture.store.stored)
        XCTAssertEqual(fixture.wrapper.deletedTags.count, 1)
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    // Unlock / lock

    func testUnlockRoundTripAfterLock() throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()

        fixture.session.lock()
        XCTAssertFalse(fixture.session.isUnlocked)
        XCTAssertThrowsError(try storedDEK(fixture.session)) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }
        XCTAssertThrowsError(try fixture.session.recordKeyMaterial()) { error in
            XCTAssertEqual(error as? VaultError, .vaultLocked)
        }

        try fixture.session.performUnlock(authenticationContext: nil)
        XCTAssertEqual(try storedDEK(fixture.session), fixedDEK)
        let material = try fixture.session.recordKeyMaterial()
        XCTAssertEqual(material.keyID, fixture.session.keyID)
    }

    func testUnlockPropagatesAuthenticationContext() throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()
        fixture.session.lock()

        let context = LAContext()
        try fixture.session.unlock(authenticationContext: context)
        XCTAssertTrue(fixture.wrapper.lastUnwrapContext === context)
    }

    func testUnlockWhenNotProvisioned() {
        let fixture = makeFixture()
        XCTAssertThrowsError(try fixture.session.unlock(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultUnlockError, .vaultNotProvisioned)
        }
    }

    func testFailedUnlockLeavesVaultUntouchedAndStaysLocked() throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()
        fixture.session.lock()

        let before = fixture.store.stored
        let createCalls = fixture.wrapper.createCallCount
        fixture.wrapper.unwrapError = .decryptionFailed

        XCTAssertThrowsError(try fixture.session.performUnlock(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultError, .decryptionFailed)
        }
        XCTAssertEqual(fixture.store.stored, before)
        XCTAssertEqual(fixture.wrapper.createCallCount, createCalls)
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    func testInvalidatedKeyFailsClosedWithoutOverwrite() throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()
        fixture.session.lock()

        let stored = try XCTUnwrap(fixture.store.stored)
        // Simulate biometric re-enrollment invalidating the Enclave key.
        try fixture.wrapper.deleteKey(tag: stored.keyTag)
        let before = fixture.store.stored

        XCTAssertThrowsError(try fixture.session.performUnlock(authenticationContext: nil)) { error in
            XCTAssertEqual(error as? VaultError, .keyInvalidatedOrMissing)
        }
        XCTAssertEqual(fixture.store.stored, before)
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    func testLockIsIdempotent() throws {
        let fixture = makeFixture()
        fixture.session.lock()
        try fixture.session.performCreateVault()
        fixture.session.lock()
        fixture.session.lock()
        XCTAssertFalse(fixture.session.isUnlocked)
    }

    // Rotation (SPEC §2)

    func testRotationAfterBiometricEnrollmentOnUnlock() throws {
        let fixture = makeFixture(biometrics: false)
        try fixture.session.performCreateVault()
        let created = try XCTUnwrap(fixture.store.stored)
        XCTAssertEqual(created.wrappingPolicy, .devicePasscodeOnly)

        fixture.session.lock()
        fixture.checker.biometricsAvailable = true
        try fixture.session.performUnlock(authenticationContext: nil)

        let rotated = try XCTUnwrap(fixture.store.stored)
        XCTAssertEqual(rotated.wrappingPolicy, .biometricCurrentSetOrDevicePasscode)
        XCTAssertEqual(rotated.rotation, 1)
        XCTAssertEqual(rotated.keyID, created.keyID) // DEK epoch unchanged
        XCTAssertNotEqual(rotated.keyTag, created.keyTag)
        XCTAssertEqual(fixture.wrapper.policiesByTag[rotated.keyTag], .biometricCurrentSetOrDevicePasscode)
        XCTAssertNil(fixture.wrapper.policiesByTag[created.keyTag]) // old key deleted
        XCTAssertEqual(try storedDEK(fixture.session), fixedDEK)

        // Nothing left to rotate.
        XCTAssertEqual(try fixture.session.rotateToBiometricPolicyIfNeeded(), false)
    }

    func testNoRotationWhenBiometricsStillUnavailable() throws {
        let fixture = makeFixture(biometrics: false)
        try fixture.session.performCreateVault()
        XCTAssertEqual(try fixture.session.rotateToBiometricPolicyIfNeeded(), false)
        XCTAssertEqual(fixture.store.stored?.wrappingPolicy, .devicePasscodeOnly)
    }

    // Lock-controller integration (real session, fake authenticator)

    func testControllerCreateVaultUnlocksThenUnlockAfterBackground() async throws {
        let fixture = makeFixture()
        let authenticator = FakeDeviceAuthenticator()
        let controller = VaultLockController(authenticator: authenticator, unlocker: fixture.session)

        await controller.createVault()
        XCTAssertTrue(controller.isUnlocked)
        XCTAssertTrue(fixture.session.isProvisioned)
        XCTAssertEqual(authenticator.authenticateCallCount, 1)

        // Second create while unlocked: no-op, no re-key.
        let createCalls = fixture.wrapper.createCallCount
        await controller.createVault()
        XCTAssertEqual(fixture.wrapper.createCallCount, createCalls)

        controller.handleDidEnterBackground()
        XCTAssertEqual(controller.state, .locked)
        XCTAssertFalse(fixture.session.isUnlocked)

        await controller.unlock()
        XCTAssertTrue(controller.isUnlocked)
        XCTAssertEqual(try storedDEK(fixture.session), fixedDEK)
    }

    func testControllerCreateVaultRefusedWithoutPasscode() async {
        let fixture = makeFixture(passcode: .passcodeNotSet)
        let authenticator = FakeDeviceAuthenticator()
        authenticator.passcodeAvailabilityResult = .passcodeNotSet
        let controller = VaultLockController(authenticator: authenticator, unlocker: fixture.session)

        await controller.createVault()
        XCTAssertEqual(controller.state, .failed(.passcodeNotSet))
        XCTAssertEqual(authenticator.authenticateCallCount, 0)
        XCTAssertNil(fixture.store.stored)
    }

    func testControllerUnlockFailureStaysLocked() async throws {
        let fixture = makeFixture()
        try fixture.session.performCreateVault()
        fixture.session.lock()
        fixture.wrapper.unwrapError = .decryptionFailed

        let controller = VaultLockController(
            authenticator: FakeDeviceAuthenticator(),
            unlocker: fixture.session
        )
        await controller.unlock()
        XCTAssertEqual(controller.state, .failed(.vaultUnavailable))
        XCTAssertFalse(fixture.session.isUnlocked)
    }
}
