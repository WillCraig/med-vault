// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Security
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

    // MARK: - Issue #1: Enclave key policy (SPEC §2)

    func testBiometricPolicyFlagsMatchSpec() {
        let flags = VaultKeyPolicy.biometricCurrentSetOrDevicePasscode.accessControlFlags
        XCTAssertTrue(flags.contains(.privateKeyUsage))
        XCTAssertTrue(flags.contains(.biometryCurrentSet))
        XCTAssertTrue(flags.contains(.or))
        XCTAssertTrue(flags.contains(.devicePasscode))
        // Decided against: these survive hostile biometric re-enrollment.
        XCTAssertFalse(flags.contains(.biometryAny))
        XCTAssertFalse(flags.contains(.userPresence))
    }

    func testPasscodeOnlyPolicyFlagsMatchSpec() {
        let flags = VaultKeyPolicy.devicePasscodeOnly.accessControlFlags
        XCTAssertTrue(flags.contains(.privateKeyUsage))
        XCTAssertTrue(flags.contains(.devicePasscode))
        XCTAssertFalse(flags.contains(.biometryCurrentSet))
        XCTAssertFalse(flags.contains(.biometryAny))
        XCTAssertFalse(flags.contains(.userPresence))
        XCTAssertFalse(flags.contains(.or))
    }

    func testKeychainAccessibilityIsWhenPasscodeSetThisDeviceOnly() {
        XCTAssertEqual(
            VaultKeyPolicy.keychainAccessibility,
            kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly as String
        )
        XCTAssertNotEqual(
            VaultKeyPolicy.keychainAccessibility,
            kSecAttrAccessibleWhenUnlockedThisDeviceOnly as String
        )
    }

    func testWrapperUsesStandardECIESVariant() {
        XCTAssertEqual(
            SecureEnclaveDEKWrapper.encryptionAlgorithm,
            .eciesEncryptionStandardX963SHA256AESGCM
        )
    }

    func testEnclaveKeyTagsAreUniquePerKeyAndRotation() {
        let keyID = UUID()
        let base = VaultKeyPolicy.enclaveKeyTag(keyID: keyID, rotation: 0)
        XCTAssertNotEqual(base, VaultKeyPolicy.enclaveKeyTag(keyID: keyID, rotation: 1))
        XCTAssertNotEqual(base, VaultKeyPolicy.enclaveKeyTag(keyID: UUID(), rotation: 0))
        XCTAssertEqual(
            SecureEnclaveDEKWrapper.applicationTag(for: base),
            Data(base.utf8)
        )
    }
}
