// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Security
import XCTest

@testable import MedVault

/// Security regression suite (Wave 1 placeholder).
///
/// This target is the permanent home for tests that must never
/// regress. Wave 1 pins the SPEC security invariants that the
/// scaffold already encodes. Future waves add cases here for, among
/// others: keys never leaving the device, plaintext never reaching
/// the store, exports refusing weak passphrases / low iteration
/// counts, and the locked state remaining the initial state.
///
/// `TestPlans/SecurityRegression.xctestplan` is the placeholder test
/// plan for this target; CI runs the target directly via
/// `-only-testing:SecurityRegressionTests`.
final class SecurityRegressionTests: XCTestCase {

    func testKeychainAccessibilityMustStayThisDeviceOnly() {
        XCTAssertEqual(VaultInfo.keychainAccessibility, "ThisDeviceOnly")
        XCTAssertTrue(VaultInfo.usesSecureEnclave)
        XCTAssertTrue(VaultInfo.keyMaterialStaysOnDevice)
    }

    func testStoreMustStayCiphertextOnly() {
        XCTAssertTrue(StoreInfo.isCiphertextOnly)
        XCTAssertTrue(StoreInfo.isOnDeviceOnly)
    }

    func testExportKDFMustNotWeaken() {
        XCTAssertGreaterThanOrEqual(ExportInfo.pbkdf2Iterations, 1_000_000)
        XCTAssertEqual(ExportInfo.kdf, "PBKDF2-HMAC-SHA256")
    }

    func testNotificationProjectionMustStayWithinBudget() {
        XCTAssertLessThanOrEqual(SchedulerInfo.localNotificationRequestBudget, 56)
        XCTAssertGreaterThan(SchedulerInfo.localNotificationRequestBudget, 0)
        XCTAssertTrue(SchedulerInfo.usesLocalNotificationsOnly)
    }

    // MARK: - Issue #1: Enclave ACL is pinned to SPEC §2

    func testEnclaveACLMustStayBiometryCurrentSetOrPasscode() {
        let biometric = VaultKeyPolicy.biometricCurrentSetOrDevicePasscode.accessControlFlags
        XCTAssertEqual(biometric, [.privateKeyUsage, .biometryCurrentSet, .or, .devicePasscode])
        let passcodeOnly = VaultKeyPolicy.devicePasscodeOnly.accessControlFlags
        XCTAssertEqual(passcodeOnly, [.privateKeyUsage, .devicePasscode])
        XCTAssertEqual(
            VaultKeyPolicy.keychainAccessibility,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String
        )
        XCTAssertEqual(
            SecureEnclaveDEKWrapper.encryptionAlgorithm,
            .eciesEncryptionStandardX963SHA256AESGCM
        )
    }

    /// On the simulator there is no Secure Enclave, so production key
    /// creation must fail closed with `.enclaveUnavailable`, leave no
    /// key behind, and never fall back to a software key (SPEC §1–§2).
    /// Real-hardware success-path verification is the remaining
    /// physical-device portion of Issue #1; simulators prove nothing
    /// about that path.
    func testEnclaveCreationFailsClosedWithoutSoftwareFallback() throws {
        #if targetEnvironment(simulator)
        let wrapper = SecureEnclaveDEKWrapper()
        let tag = VaultKeyPolicy.enclaveKeyTag(keyID: UUID(), rotation: 0)
        XCTAssertFalse(wrapper.keyExists(tag: tag))
        XCTAssertThrowsError(
            try wrapper.createKey(tag: tag, policy: .biometricCurrentSetOrDevicePasscode)
        ) { error in
            XCTAssertEqual(error as? VaultError, .enclaveUnavailable)
        }
        XCTAssertFalse(wrapper.keyExists(tag: tag))
        XCTAssertThrowsError(
            try wrapper.wrapDEK(Data(repeating: 0x01, count: 32), tag: tag)
        ) { error in
            XCTAssertEqual(error as? VaultError, .keyInvalidatedOrMissing)
        }
        #else
        throw XCTSkip("Simulator fail-closed assertion does not apply on Enclave hardware.")
        #endif
    }
}
