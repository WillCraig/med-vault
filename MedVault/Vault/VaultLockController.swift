// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Combine
import LocalAuthentication

/// User-presentable lock failures. Every case is recoverable: the vault
/// stays locked, nothing is created or overwritten, and the user can retry.
enum VaultLockFailure: Equatable {
    /// No device passcode is set. Vault creation is refused (SPEC §2) and
    /// the lock gate must show the passcode-removal data-loss disclosure.
    case passcodeNotSet
    /// Passcode status could not be confirmed. Fail closed like
    /// `passcodeNotSet`, but with "could not verify" copy.
    case passcodeStatusUnknown
    /// Authentication was presented and did not succeed.
    case authenticationFailed
    /// Biometry is locked out; the device passcode path remains available.
    case biometryLockout
    /// Authentication is unavailable right now (not enrolled, etc.).
    case authenticationUnavailable
    /// The vault session refused to unlock (Enclave key, GCM, corrupt
    /// store, or no vault provisioned yet). The app must never fall back
    /// to plaintext or a software key (SPEC §1).
    case vaultUnavailable
}

/// Observable lock state for the app shell.
///
/// State machine (SPEC §2):
/// - starts `.locked` (and snapshot-obscured) on launch;
/// - `.locked`/`.failed` --unlock()--> `.authenticating` --success-->
///   `.unlocked`, --any failure--> `.failed` (recoverable, still locked);
/// - entering the background from *any* state locks immediately and
///   synchronously (`handleDidEnterBackground()` / `lock()`), dropping
///   the vault session;
/// - resigning active only obscures the snapshot (`isSnapshotObscured`),
///   retaining `.unlocked` for the brief `.inactive` tolerance (calls,
///   system prompts such as Face ID itself); becoming active again
///   lifts the cover if still unlocked.
///
/// A monotonically increasing attempt counter guards the async boundary:
/// if the app locks while an authentication prompt is in flight, the
/// late-arriving success is discarded and the vault is never unlocked
/// behind the user's back.
@MainActor
final class VaultLockController: ObservableObject {
    /// Current lock state. The app starts locked; there is no unlocked
    /// initial state.
    @Published private(set) var state: VaultLockState = .locked

    /// Whether the app-switcher snapshot must be obscured right now.
    ///
    /// Set synchronously on resign-active (before the system snapshot is
    /// taken) and on lock; cleared only on becoming active while unlocked
    /// or on a fresh successful unlock. While locked this stays `true`
    /// and the (PHI-free) lock gate is shown above the privacy cover.
    @Published private(set) var isSnapshotObscured = true

    private let authenticator: DeviceAuthenticating
    private let unlocker: VaultSessionUnlocking

    /// Incremented on every unlock attempt and every lock, so a stale
    /// in-flight authentication can be recognised and discarded.
    private var unlockAttemptID = 0

    /// Localized reason shown by the system authentication prompt.
    static let unlockReason = "Unlock MedVault to view your medication record."

    /// Localized reason for the first-run vault creation prompt.
    static let createReason = "Create your MedVault vault. Your device passcode protects your vault key."

    init(authenticator: DeviceAuthenticating, unlocker: VaultSessionUnlocking) {
        self.authenticator = authenticator
        self.unlocker = unlocker
    }

    var isUnlocked: Bool {
        state == .unlocked
    }

    /// Convenience for views: a failure is present and retryable.
    var lockFailure: VaultLockFailure? {
        if case .failed(let failure) = state {
            return failure
        }
        return nil
    }

    /// Whether a vault exists on this device (session layer decides).
    /// The lock gate uses this to offer creation on first run instead
    /// of an unlock that can never succeed.
    var isProvisioned: Bool {
        unlocker.isProvisioned
    }

    /// Attempts to unlock: passcode gate, then `deviceOwnerAuthentication`,
    /// then the vault session. Any failure leaves the app locked with a
    /// recoverable `.failed` state; nothing is created or re-keyed here.
    func unlock() async {
        switch state {
        case .authenticating, .unlocked:
            return
        case .locked, .failed:
            break
        }

        // SPEC §2: vault creation/use is refused without a device passcode.
        // Re-checked on every attempt so setting a passcode (or removing
        // one) is honoured immediately.
        switch authenticator.passcodeAvailability {
        case .passcodeNotSet:
            state = .failed(.passcodeNotSet)
            return
        case .cannotDetermine:
            state = .failed(.passcodeStatusUnknown)
            return
        case .passcodeSet:
            break
        }

        unlockAttemptID += 1
        let attempt = unlockAttemptID
        state = .authenticating

        let authenticationContext: LAContext
        do {
            authenticationContext = try await authenticator.authenticate(reason: Self.unlockReason)
        } catch let error as DeviceAuthenticationError {
            guard attempt == unlockAttemptID else { return }
            state = Self.state(for: error)
            return
        } catch {
            guard attempt == unlockAttemptID else { return }
            state = .failed(.authenticationUnavailable)
            return
        }

        // The app may have locked (backgrounded) while the prompt was up.
        // A late success must not unlock the vault.
        guard attempt == unlockAttemptID, state == .authenticating else { return }

        do {
            try unlocker.unlock(authenticationContext: authenticationContext)
        } catch {
            // Fail closed: recoverable error, still locked, vault file and
            // keys untouched. Never re-key, never fall back to plaintext.
            state = .failed(.vaultUnavailable)
            return
        }

        state = .unlocked
        isSnapshotObscured = false
    }

    /// Creates the vault on first run (no vault provisioned yet), then
    /// leaves the app unlocked.
    ///
    /// Reachable only while the session reports no vault exists; when a
    /// vault is already provisioned this is a no-op, and the session
    /// layer additionally refuses to create over an existing vault.
    /// So creation can never overwrite or silently re-key a vault
    /// (SPEC §1), and the unlock path above has no create operation.
    /// Same passcode gate and recoverable-failure handling as `unlock()`.
    func createVault() async {
        switch state {
        case .authenticating, .unlocked:
            return
        case .locked, .failed:
            break
        }

        guard !unlocker.isProvisioned else { return }

        switch authenticator.passcodeAvailability {
        case .passcodeNotSet:
            state = .failed(.passcodeNotSet)
            return
        case .cannotDetermine:
            state = .failed(.passcodeStatusUnknown)
            return
        case .passcodeSet:
            break
        }

        unlockAttemptID += 1
        let attempt = unlockAttemptID
        state = .authenticating

        let authenticationContext: LAContext
        do {
            authenticationContext = try await authenticator.authenticate(reason: Self.createReason)
        } catch let error as DeviceAuthenticationError {
            guard attempt == unlockAttemptID else { return }
            state = Self.state(for: error)
            return
        } catch {
            guard attempt == unlockAttemptID else { return }
            state = .failed(.authenticationUnavailable)
            return
        }

        guard attempt == unlockAttemptID, state == .authenticating else { return }

        do {
            try unlocker.createVault(authenticationContext: authenticationContext)
        } catch {
            // Fail closed: still locked, nothing provisioned or
            // overwritten. Never fall back to a software key.
            state = .failed(.vaultUnavailable)
            return
        }

        state = .unlocked
        isSnapshotObscured = false
    }

    /// Maps an authentication failure onto the next lock state.
    /// Cancellation returns to plain `.locked` (not an error state).
    private static func state(for error: DeviceAuthenticationError) -> VaultLockState {
        switch error {
        case .userCancelled:
            return .locked
        case .authenticationFailed:
            return .failed(.authenticationFailed)
        case .biometryLockout:
            return .failed(.biometryLockout)
        case .passcodeNotSet:
            return .failed(.passcodeNotSet)
        case .unavailable, .unknown:
            return .failed(.authenticationUnavailable)
        }
    }

    /// Locks immediately and synchronously: cancels any in-flight prompt
    /// and drops the vault session (DEK + plaintext caches, SPEC §2).
    func lock() {
        unlockAttemptID += 1
        authenticator.cancelAuthentication()
        unlocker.lock()
        state = .locked
        isSnapshotObscured = true
    }

    // MARK: - App lifecycle (called synchronously from UIKit notifications)

    /// `willResignActive`: obscure the app-switcher snapshot *now*.
    ///
    /// State is retained (brief `.inactive` tolerance for calls and system
    /// prompts, SPEC §2); the privacy cover prevents the snapshot — and
    /// any shoulder-surfing during the call — from showing content.
    func handleWillResignActive() {
        isSnapshotObscured = true
    }

    /// `didBecomeActive`: lift the cover if we are still unlocked.
    func handleDidBecomeActive() {
        if state == .unlocked {
            isSnapshotObscured = false
        }
    }

    /// `didEnterBackground`: lock immediately, dropping the vault session.
    func handleDidEnterBackground() {
        lock()
    }

    /// Protected data became unavailable (device passcode removed/locked
    /// at the system level): lock, fail closed. The vault session cannot
    /// legally remain open without Data Protection.
    func handleProtectedDataWillBecomeUnavailable() {
        lock()
    }
}

/// Lock states for `VaultLockController` (SPEC §2 lock behaviour).
enum VaultLockState: Equatable {
    case locked
    case authenticating
    case unlocked
    case failed(VaultLockFailure)
}
