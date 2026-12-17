// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import LocalAuthentication

@testable import MedVault

/// Hand-written fake authenticator (SPEC §11: protocol fakes, no sleep()).
@MainActor
final class FakeDeviceAuthenticator: DeviceAuthenticating {
    var passcodeAvailabilityResult: PasscodeAvailability = .passcodeSet

    enum Behavior {
        case success
        case failure(DeviceAuthenticationError)
        /// Suspends until `releaseSuspendedAuthentication()` is called.
        case suspended
    }

    var behavior: Behavior = .success
    private(set) var authenticateCallCount = 0
    private(set) var cancelCallCount = 0
    private var suspendedContinuation: CheckedContinuation<Void, Error>?

    var passcodeAvailability: PasscodeAvailability {
        passcodeAvailabilityResult
    }

    func authenticate(reason: String) async throws -> LAContext {
        authenticateCallCount += 1
        switch behavior {
        case .success:
            return LAContext()
        case .failure(let error):
            throw error
        case .suspended:
            try await withCheckedThrowingContinuation { continuation in
                suspendedContinuation = continuation
            }
        }
        return LAContext()
    }

    func releaseSuspendedAuthentication() {
        suspendedContinuation?.resume()
        suspendedContinuation = nil
    }

    /// Deterministic handshake (no wall-clock sleeps): yields until the
    /// suspended authentication has actually begun. Bounded so a broken
    /// harness fails fast instead of hanging the suite.
    func waitUntilAuthenticationStarted() async {
        for _ in 0..<10_000 where authenticateCallCount == 0 {
            await Task.yield()
        }
    }

    func cancelAuthentication() {
        cancelCallCount += 1
    }
}

/// Hand-written fake vault session. Deliberately has no "create vault"
/// operation: the lock controller cannot re-key from this layer.
@MainActor
final class FakeVaultUnlocker: VaultSessionUnlocking {
    var unlockError: VaultUnlockError?
    private(set) var unlockCallCount = 0
    private(set) var lockCallCount = 0

    func unlock() throws {
        unlockCallCount += 1
        if let unlockError {
            throw unlockError
        }
    }

    func lock() {
        lockCallCount += 1
    }
}

@MainActor
final class VaultLockControllerTests: XCTestCase {

    private func makeController(
        authenticator: FakeDeviceAuthenticator? = nil,
        unlocker: FakeVaultUnlocker? = nil
    ) -> VaultLockController {
        VaultLockController(
            authenticator: authenticator ?? FakeDeviceAuthenticator(),
            unlocker: unlocker ?? FakeVaultUnlocker()
        )
    }

    func testStartsLockedAndSnapshotObscured() {
        let controller = makeController()
        XCTAssertEqual(controller.state, .locked)
        XCTAssertFalse(controller.isUnlocked)
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertNil(controller.lockFailure)
    }

    func testPasscodeNotSetRefusesBeforeAuthenticatingOrUnlocking() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.passcodeAvailabilityResult = .passcodeNotSet
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.passcodeNotSet))
        XCTAssertEqual(authenticator.authenticateCallCount, 0)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
        XCTAssertFalse(controller.isUnlocked)
    }

    func testPasscodeStatusUnknownRefusesBeforeAuthenticatingOrUnlocking() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.passcodeAvailabilityResult = .cannotDetermine
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.passcodeStatusUnknown))
        XCTAssertEqual(authenticator.authenticateCallCount, 0)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
    }

    func testSuccessfulAuthenticationAndVaultUnlockUnlocks() async {
        let authenticator = FakeDeviceAuthenticator()
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .unlocked)
        XCTAssertTrue(controller.isUnlocked)
        XCTAssertFalse(controller.isSnapshotObscured)
        XCTAssertEqual(unlocker.unlockCallCount, 1)
    }

    func testAuthenticationFailureStaysLockedAndVaultSessionNeverCalled() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.behavior = .failure(.authenticationFailed)
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.authenticationFailed))
        XCTAssertFalse(controller.isUnlocked)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
    }

    func testUserCancellationReturnsToPlainLockedState() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.behavior = .failure(.userCancelled)
        let controller = makeController(authenticator: authenticator)

        await controller.unlock()

        XCTAssertEqual(controller.state, .locked)
        XCTAssertNil(controller.lockFailure)
    }

    func testBiometryLockoutMapsToFailedState() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.behavior = .failure(.biometryLockout)
        let controller = makeController(authenticator: authenticator)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.biometryLockout))
    }

    func testVaultUnlockFailureFailsClosedAndRetryCanSucceed() async {
        let authenticator = FakeDeviceAuthenticator()
        let unlocker = FakeVaultUnlocker()
        unlocker.unlockError = .keyUnavailable
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.vaultUnavailable))
        XCTAssertFalse(controller.isUnlocked)

        // Recoverable: fixing the cause and retrying unlocks normally.
        unlocker.unlockError = nil
        await controller.unlock()
        XCTAssertEqual(controller.state, .unlocked)
    }

    func testResignActiveObscuresSnapshotSynchronouslyWithoutLocking() async {
        let controller = makeController()
        await controller.unlock()
        XCTAssertFalse(controller.isSnapshotObscured)

        controller.handleWillResignActive()

        // Synchronous: cover is on immediately, unlocked state retained
        // (brief .inactive tolerance for calls / system prompts, SPEC §2).
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertEqual(controller.state, .unlocked)
    }

    func testBecomeActiveLiftsCoverOnlyWhileUnlocked() async {
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(unlocker: unlocker)
        await controller.unlock()

        controller.handleWillResignActive()
        controller.handleDidBecomeActive()
        XCTAssertFalse(controller.isSnapshotObscured)
        XCTAssertEqual(controller.state, .unlocked)

        // While locked, becoming active must not lift the cover.
        controller.lock()
        controller.handleDidBecomeActive()
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertEqual(controller.state, .locked)
    }

    func testEnteringBackgroundLocksImmediatelyAndDropsVaultSession() async {
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(unlocker: unlocker)
        await controller.unlock()
        XCTAssertEqual(unlocker.lockCallCount, 0)

        // No await: backgrounding must lock synchronously (SPEC §2).
        controller.handleDidEnterBackground()

        XCTAssertEqual(controller.state, .locked)
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertEqual(unlocker.lockCallCount, 1)
    }

    func testBackgroundDuringAuthenticationDiscardsLateSuccess() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.behavior = .suspended
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        let unlockTask = Task { await controller.unlock() }
        // Let the attempt reach the suspended prompt (deterministic handshake).
        await authenticator.waitUntilAuthenticationStarted()
        XCTAssertEqual(controller.state, .authenticating)
        XCTAssertEqual(authenticator.authenticateCallCount, 1)

        controller.handleDidEnterBackground()
        XCTAssertEqual(controller.state, .locked)

        authenticator.releaseSuspendedAuthentication()
        await unlockTask.value

        // The late Face ID success must not unlock a backgrounded vault.
        XCTAssertEqual(controller.state, .locked)
        XCTAssertFalse(controller.isUnlocked)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
    }

    func testSecondUnlockWhileAuthenticatingIsIgnored() async {
        let authenticator = FakeDeviceAuthenticator()
        authenticator.behavior = .suspended
        let controller = makeController(authenticator: authenticator)

        let unlockTask = Task { await controller.unlock() }
        await authenticator.waitUntilAuthenticationStarted()
        XCTAssertEqual(controller.state, .authenticating)
        await controller.unlock()

        XCTAssertEqual(authenticator.authenticateCallCount, 1)

        authenticator.releaseSuspendedAuthentication()
        await unlockTask.value
        XCTAssertEqual(controller.state, .unlocked)
    }

    func testLockIsIdempotentAndCancelsAuthentication() {
        let authenticator = FakeDeviceAuthenticator()
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(authenticator: authenticator, unlocker: unlocker)

        controller.lock()
        controller.lock()

        XCTAssertEqual(controller.state, .locked)
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertGreaterThanOrEqual(unlocker.lockCallCount, 1)
        XCTAssertGreaterThanOrEqual(authenticator.cancelCallCount, 1)
    }

    func testPasscodeRecheckedOnEveryAttempt() async {
        let authenticator = FakeDeviceAuthenticator()
        let controller = makeController(authenticator: authenticator)

        await controller.unlock()
        XCTAssertEqual(controller.state, .unlocked)

        controller.handleDidEnterBackground()
        authenticator.passcodeAvailabilityResult = .passcodeNotSet
        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.passcodeNotSet))
        XCTAssertFalse(controller.isUnlocked)
    }

    func testProtectedDataUnavailableLocks() async {
        let unlocker = FakeVaultUnlocker()
        let controller = makeController(unlocker: unlocker)
        await controller.unlock()

        controller.handleProtectedDataWillBecomeUnavailable()

        XCTAssertEqual(controller.state, .locked)
        XCTAssertEqual(unlocker.lockCallCount, 1)
    }
}

/// Pins the framework-error mapping at the `LocalAuthentication` boundary.
final class DeviceAuthenticationErrorMappingTests: XCTestCase {

    func testMapsKnownLAErrors() {
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: LAErrorDomain, code: LAError.Code.userCancel.rawValue)
            ),
            .userCancelled
        )
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: LAErrorDomain, code: LAError.Code.authenticationFailed.rawValue)
            ),
            .authenticationFailed
        )
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: LAErrorDomain, code: LAError.Code.biometryLockout.rawValue)
            ),
            .biometryLockout
        )
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: LAErrorDomain, code: LAError.Code.passcodeNotSet.rawValue)
            ),
            .passcodeNotSet
        )
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: LAErrorDomain, code: LAError.Code.biometryNotAvailable.rawValue)
            ),
            .unavailable
        )
    }

    func testMapsForeignErrorsToUnknown() {
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                NSError(domain: "com.example.other", code: 42)
            ),
            .unknown
        )
        XCTAssertEqual(
            LocalAuthenticationDeviceAuthenticator.mapErrorCode(
                DeviceAuthenticationError.userCancelled
            ),
            .userCancelled
        )
    }
}
