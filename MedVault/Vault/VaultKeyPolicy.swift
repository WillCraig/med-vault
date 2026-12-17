// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import Security

/// Secure Enclave access-control policy for the key that wraps the
/// data-encryption key (SPEC §2, decided).
///
/// The biometric variant is `[.privateKeyUsage, .biometryCurrentSet,
/// .or, .devicePasscode]`: enrolling a new biometric invalidates the
/// key (deliberately rejecting `.userPresence`/`.biometryAny`, which
/// survive hostile re-enrollment), while the device passcode — the
/// root of trust — always works. When no biometrics are enrolled at
/// creation time the passcode-only policy is used instead, and the
/// vault rotates to the biometric policy after enrollment while
/// unlocked (SPEC §2, decided).
enum VaultKeyPolicy: String, Codable, Equatable, CaseIterable {
    case biometricCurrentSetOrDevicePasscode
    case devicePasscodeOnly

    /// Keychain accessibility for all vault key material.
    ///
    /// `WhenPasscodeSetThisDeviceOnly` items are deleted by the
    /// system when the passcode is removed and can never move to
    /// another device via backup. This deletion consequence is
    /// disclosed before the first medication is entered (SPEC §2–§3).
    static let keychainAccessibility: String =
        kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String

    /// `SecAccessControlCreateWithFlags` flags for this policy.
    var accessControlFlags: SecAccessControlCreateFlags {
        switch self {
        case .biometricCurrentSetOrDevicePasscode:
            return [.privateKeyUsage, .biometryCurrentSet, .or, .devicePasscode]
        case .devicePasscodeOnly:
            return [.privateKeyUsage, .devicePasscode]
        }
    }

    /// Application tag for the Enclave key wrapping the DEK belonging
    /// to `keyID`, at the given rotation generation. A fresh tag is
    /// used per rotation so a replacement key can be created and the
    /// DEK re-wrapped before the old key is deleted.
    static func enclaveKeyTag(keyID: UUID, rotation: Int) -> String {
        "com.willcraig.medvault.enclave.\(keyID.uuidString.lowercased()).r\(rotation)"
    }
}
