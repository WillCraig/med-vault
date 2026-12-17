// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest

final class MedVaultUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// The locked state must be the first thing shown on launch.
    func testLaunchShowsLockGateFirst() throws {
        let app = XCUIApplication()
        app.launch()

        let title = app.staticTexts["lockGate.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        XCTAssertEqual(title.label, "MedVault is locked")
        XCTAssertTrue(app.buttons["lockGate.unlockButton"].exists)
    }

    /// Locked launch must not expose Today content in the accessibility
    /// tree before a successful unlock (SPEC §2; the interactive unlock
    /// journey with enrolled biometrics belongs to the UI flow suite,
    /// issue #22 — simulators here have no enrolled passcode/biometrics,
    /// so tapping Unlock must stay on the lock gate).
    func testLockedLaunchDoesNotShowTodayContent() throws {
        let app = XCUIApplication()
        app.launch()

        let title = app.staticTexts["lockGate.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10))

        let todayPlaceholder = app.staticTexts["Nothing scheduled today"]
        XCTAssertFalse(todayPlaceholder.exists)

        let unlockButton = app.buttons["lockGate.unlockButton"]
        XCTAssertTrue(unlockButton.exists)
        unlockButton.tap()

        XCTAssertFalse(app.staticTexts["Nothing scheduled today"].exists)
        XCTAssertTrue(app.staticTexts["lockGate.title"].exists)
    }
}
