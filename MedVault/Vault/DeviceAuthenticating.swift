// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import LocalAuthentication

/// Whether a device passcode is set, as far as the app can tell (SPEC §2).
///
/// Vault creation is refused without a device passcode (SPEC §2, deep-dive
/// decision: the device passcode is the root of trust; there is no separate
/// app PIN in v1). The app can never silently "proceed without a passcode".
enum PasscodeAvailability: Equatable {
    /// A passcode (or passcode-backed `deviceOwnerAuthentication`) is usable.
    case passcodeSet
    /// The device reports `passcodeNotSet`: the user must set a passcode first.
    case passcodeNotSet
    /// The status could not be determined (other `canEvaluatePolicy` errors).
    /// Callers must fail closed: treat this like `passcodeNotSet`.
    case cannotDetermine
}

/// Authentication failures surfaced by `DeviceAuthenticating`.
///
/// This is a deliberately small, app-owned vocabulary. The underlying
/// `LocalAuthentication` errors are mapped at the boundary so the lock
/// controller never depends on framework error codes.
enum DeviceAuthenticationError: Error, Equatable {
    /// The user cancelled (or the system cancelled, e.g. we invalidated the
    /// context because the app backgrounded). Not an error state for the UI:
    /// the vault simply stays locked.
    case userCancelled
    /// Biometrics/passcode did not match.
    case authenticationFailed
    /// Biometry is locked out after too many failures; passcode still works.
    case biometryLockout
    /// No device passcode is set.
    case passcodeNotSet
    /// Authentication is currently unavailable for another reason.
    case unavailable
    /// Any other failure. Fail closed.
    case unknown
}

/// Boundary between the lock lifecycle and `LocalAuthentication`.
///
/// Production uses `LocalAuthenticationDeviceAuthenticator`; tests inject
/// hand-written fakes (SPEC §11). All methods map to SPEC §2:
/// unlock gate is `deviceOwnerAuthentication` (biometrics or passcode).
protocol DeviceAuthenticating: AnyObject {
    /// Passcode availability for the vault-creation / unlock gate.
    var passcodeAvailability: PasscodeAvailability { get }

    /// Runs a `deviceOwnerAuthentication` evaluation.
    ///
    /// - Returns: the `LAContext` that was just evaluated successfully.
    ///   The vault session hands this context to the Secure Enclave
    ///   unwrap so key use satisfies the Enclave ACL without a second
    ///   system prompt for the same unlock (SPEC §2).
    /// - Throws: `DeviceAuthenticationError` on any failure. Never returns
    ///   successfully without a genuine biometric or passcode success.
    func authenticate(reason: String) async throws -> LAContext

    /// Cancels any in-flight evaluation (used when the app locks mid-prompt,
    /// e.g. on entering the background).
    func cancelAuthentication()
}

/// Production `DeviceAuthenticating` backed by `LocalAuthentication`.
final class LocalAuthenticationDeviceAuthenticator: DeviceAuthenticating {
    private var activeContext: LAContext?

    var passcodeAvailability: PasscodeAvailability {
        let context = LAContext()
        var evaluationError: NSError?
        if context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evaluationError) {
            // `deviceOwnerAuthentication` can only evaluate when a passcode
            // is set (biometry cannot be enrolled/used without one), so a
            // successful evaluation here means the passcode gate is usable.
            return .passcodeSet
        }
        if let evaluationError,
           evaluationError.code == LAError.Code.passcodeNotSet.rawValue {
            return .passcodeNotSet
        }
        return .cannotDetermine
    }

    func authenticate(reason: String) async throws -> LAContext {
        let context = LAContext()
        activeContext = context

        // Fail before prompting when evaluation is impossible (no passcode,
        // biometry lockout with no usable fallback, ...). This surfaces the
        // precise mapped error instead of a generic prompt failure.
        var evaluationError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evaluationError) else {
            activeContext = nil
            throw Self.mapErrorCode((evaluationError as Error?) ?? DeviceAuthenticationError.unknown)
        }

        do {
            let success = try await context.evaluatePolicy(
                .deviceOwnerAuthentication,
                localizedReason: reason
            )
            activeContext = nil
            guard success else {
                throw DeviceAuthenticationError.authenticationFailed
            }
            return context
        } catch let error as DeviceAuthenticationError {
            activeContext = nil
            throw error
        } catch {
            activeContext = nil
            throw Self.mapErrorCode(error)
        }
    }

    func cancelAuthentication() {
        activeContext?.invalidate()
        activeContext = nil
    }

    /// Maps any underlying error (framework or otherwise) onto the
    /// app-owned vocabulary. Unknown errors fail closed as `.unknown`.
    static func mapErrorCode(_ error: Error) -> DeviceAuthenticationError {
        if let mapped = error as? DeviceAuthenticationError {
            return mapped
        }
        let nsError = error as NSError
        guard nsError.domain == LAErrorDomain else {
            return .unknown
        }
        // `LAError.Code` is an Objective-C enum imported as a struct, so
        // unknown future cases cannot be exhaustively switched here; the
        // app-owned `DeviceAuthenticationError` switch that consumes this
        // mapping is exhaustive (see `VaultLockController`).
        switch LAError.Code(rawValue: nsError.code) {
        case .userCancel, .systemCancel, .appCancel, .notInteractive:
            return .userCancelled
        case .authenticationFailed:
            return .authenticationFailed
        case .biometryLockout:
            return .biometryLockout
        case .passcodeNotSet:
            return .passcodeNotSet
        case .biometryNotAvailable, .biometryNotEnrolled, .invalidContext:
            return .unavailable
        default:
            return .unknown
        }
    }
}
