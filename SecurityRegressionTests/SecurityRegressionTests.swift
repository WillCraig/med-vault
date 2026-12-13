// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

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
}
