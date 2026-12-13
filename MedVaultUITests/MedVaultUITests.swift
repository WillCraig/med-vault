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

    /// The placeholder unlock reveals the Today placeholder.
    func testUnlockPlaceholderShowsToday() throws {
        let app = XCUIApplication()
        app.launch()

        let unlockButton = app.buttons["lockGate.unlockButton"]
        XCTAssertTrue(unlockButton.waitForExistence(timeout: 10))
        unlockButton.tap()

        let todayPlaceholder = app.staticTexts["Nothing scheduled today"]
        XCTAssertTrue(todayPlaceholder.waitForExistence(timeout: 10))
    }
}
