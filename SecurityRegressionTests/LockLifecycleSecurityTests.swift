// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import LocalAuthentication
import XCTest

@testable import MedVault

/// Security regression pins for the SPEC §2 lock lifecycle (issue #2).
///
/// These tests are part of the non-skippable SecurityRegression suite:
/// the app must start locked, backgrounding must lock synchronously, the
/// app-switcher snapshot must be obscured synchronously on resign-active,
/// and no failure path may fall through to an unlocked/plaintext state or
/// re-key the vault.

@MainActor
private final class SecurityFakeAuthenticator: DeviceAuthenticating {
    var passcodeAvailabilityResult: PasscodeAvailability = .passcodeSet

    enum Behavior {
        case success
        case failure(DeviceAuthenticationError)
        case suspended
    }

    var behavior: Behavior = .success
    private(set) var authenticateCallCount = 0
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
    /// suspended authentication has actually begun. Bounded to fail fast.
    func waitUntilAuthenticationStarted() async {
        for _ in 0..<10_000 where authenticateCallCount == 0 {
            await Task.yield()
        }
    }

    func cancelAuthentication() {}
}

@MainActor
private final class SecurityFakeUnlocker: VaultSessionUnlocking {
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
final class LockLifecycleSecurityTests: XCTestCase {

    func testAppNeverStartsUnlockedOrUnobscured() {
        let controller = VaultLockController(
            authenticator: SecurityFakeAuthenticator(),
            unlocker: SecurityFakeUnlocker()
        )

        XCTAssertEqual(controller.state, .locked)
        XCTAssertFalse(controller.isUnlocked)
        XCTAssertTrue(controller.isSnapshotObscured)
    }

    func testBackgroundingLocksSynchronouslyAndDropsVaultSession() async {
        let unlocker = SecurityFakeUnlocker()
        let controller = VaultLockController(
            authenticator: SecurityFakeAuthenticator(),
            unlocker: unlocker
        )
        await controller.unlock()
        XCTAssertTrue(controller.isUnlocked)

        // No await between the lifecycle event and the assertions: this
        // must be decided synchronously on the lock path (SPEC §2).
        controller.handleDidEnterBackground()

        XCTAssertEqual(controller.state, .locked)
        XCTAssertTrue(controller.isSnapshotObscured)
        XCTAssertEqual(unlocker.lockCallCount, 1)
    }

    func testResignActiveObscuresSnapshotSynchronously() async {
        let unlocker = SecurityFakeUnlocker()
        let controller = VaultLockController(
            authenticator: SecurityFakeAuthenticator(),
            unlocker: unlocker
        )
        await controller.unlock()
        XCTAssertFalse(controller.isSnapshotObscured)

        controller.handleWillResignActive()

        XCTAssertTrue(controller.isSnapshotObscured)
        // Brief .inactive tolerance (SPEC §2): still unlocked, but the
        // snapshot is covered; the session is not dropped yet.
        XCTAssertTrue(controller.isUnlocked)
        XCTAssertEqual(unlocker.lockCallCount, 0)
    }

    func testNoPasscodeRefusesBeforeAuthenticationOrVaultAccess() async {
        let authenticator = SecurityFakeAuthenticator()
        authenticator.passcodeAvailabilityResult = .passcodeNotSet
        let unlocker = SecurityFakeUnlocker()
        let controller = VaultLockController(authenticator: authenticator, unlocker: unlocker)

        await controller.unlock()

        XCTAssertEqual(controller.state, .failed(.passcodeNotSet))
        XCTAssertEqual(authenticator.authenticateCallCount, 0)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
        XCTAssertFalse(controller.isUnlocked)
    }

    func testEveryAuthenticationFailureStaysLockedAndNeverTouchesVault() async {
        let failures: [(DeviceAuthenticationError, VaultLockState)] = [
            (.authenticationFailed, .failed(.authenticationFailed)),
            (.biometryLockout, .failed(.biometryLockout)),
            (.passcodeNotSet, .failed(.passcodeNotSet)),
            (.unavailable, .failed(.authenticationUnavailable)),
            (.unknown, .failed(.authenticationUnavailable)),
        ]

        for (authError, expectedState) in failures {
            let authenticator = SecurityFakeAuthenticator()
            authenticator.behavior = .failure(authError)
            let unlocker = SecurityFakeUnlocker()
            let controller = VaultLockController(authenticator: authenticator, unlocker: unlocker)

            await controller.unlock()

            XCTAssertEqual(controller.state, expectedState, "auth error: \(authError)")
            XCTAssertEqual(unlocker.unlockCallCount, 0, "auth error: \(authError)")
            XCTAssertFalse(controller.isUnlocked, "auth error: \(authError)")
        }
    }

    func testEveryVaultFailureFailsClosedWithoutUnlocking() async {
        let vaultErrors: [VaultUnlockError] = [
            .vaultNotProvisioned, .keyUnavailable, .decryptionFailed, .corruptStore,
        ]

        for vaultError in vaultErrors {
            let unlocker = SecurityFakeUnlocker()
            unlocker.unlockError = vaultError
            let controller = VaultLockController(
                authenticator: SecurityFakeAuthenticator(),
                unlocker: unlocker
            )

            await controller.unlock()

            XCTAssertEqual(controller.state, .failed(.vaultUnavailable), "vault error: \(vaultError)")
            XCTAssertFalse(controller.isUnlocked, "vault error: \(vaultError)")
            XCTAssertTrue(controller.isSnapshotObscured, "vault error: \(vaultError)")
        }
    }

    func testBackgroundDuringAuthenticationDiscardsLateSuccess() async {
        let authenticator = SecurityFakeAuthenticator()
        authenticator.behavior = .suspended
        let unlocker = SecurityFakeUnlocker()
        let controller = VaultLockController(authenticator: authenticator, unlocker: unlocker)

        let unlockTask = Task { await controller.unlock() }
        await authenticator.waitUntilAuthenticationStarted()
        XCTAssertEqual(controller.state, .authenticating)
        XCTAssertEqual(authenticator.authenticateCallCount, 1)

        controller.handleDidEnterBackground()
        authenticator.releaseSuspendedAuthentication()
        await unlockTask.value

        XCTAssertEqual(controller.state, .locked)
        XCTAssertEqual(unlocker.unlockCallCount, 0)
        XCTAssertFalse(controller.isUnlocked)
    }

    func testProductionUnlockerFailsClosedUntilVaultSessionExists() {
        let unlocker = UnprovisionedVaultUnlocker()

        XCTAssertThrowsError(try unlocker.unlock()) { error in
            XCTAssertEqual(error as? VaultUnlockError, .vaultNotProvisioned)
        }
    }
}
