// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest

@testable import MedVault

final class MedVaultTests: XCTestCase {

    // MARK: - SPEC invariants recorded by the Wave 1 scaffold

    func testVaultKeychainAccessibilityIsThisDeviceOnly() {
        XCTAssertEqual(VaultInfo.keychainAccessibility, "ThisDeviceOnly")
        XCTAssertTrue(VaultInfo.usesSecureEnclave)
        XCTAssertTrue(VaultInfo.keyMaterialStaysOnDevice)
    }

    func testStoreIsCiphertextOnlyAndOnDevice() {
        XCTAssertTrue(StoreInfo.isCiphertextOnly)
        XCTAssertTrue(StoreInfo.isOnDeviceOnly)
    }

    func testDomainRecordsCoreRecordKinds() {
        XCTAssertEqual(DomainInfo.recordKinds, ["record", "course", "revision", "event"])
        XCTAssertTrue(DomainInfo.derivesOccurrences)
        XCTAssertTrue(DomainInfo.computesAdherence)
    }

    func testSchedulerRespectsNotificationBudget() {
        XCTAssertEqual(SchedulerInfo.localNotificationRequestBudget, 56)
        XCTAssertTrue(SchedulerInfo.usesLocalNotificationsOnly)
    }

    func testExportParametersMatchSpec() {
        XCTAssertEqual(ExportInfo.fileExtension, "mvault")
        XCTAssertEqual(ExportInfo.kdf, "PBKDF2-HMAC-SHA256")
        XCTAssertEqual(ExportInfo.pbkdf2Iterations, 1_000_000)
    }
}
