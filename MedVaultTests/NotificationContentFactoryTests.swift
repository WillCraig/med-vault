// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UserNotifications

@testable import MedVault

final class NotificationContentFactoryTests: XCTestCase {

    private let occurrenceID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    private let detail = NotificationDetail(medicationName: "ExampleMed", doseText: "2 tablets")

    func testGenericDoseContentUsesExactSpecStringsByDefault() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue
        )

        XCTAssertEqual(content.title, "MedVault reminder")
        XCTAssertEqual(content.body, "A scheduled dose is due. Tap to view.")
        XCTAssertEqual(content.categoryIdentifier, NotificationCategoryID.doseReminder)
    }

    func testDetailIsIgnoredWhenOptInIsOff() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: detail,
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: false)
        )

        XCTAssertEqual(content.title, "MedVault reminder")
        XCTAssertEqual(content.body, "A scheduled dose is due. Tap to view.")
        XCTAssertFalse(content.title.contains(detail.medicationName))
        XCTAssertFalse(content.body.contains(detail.doseText))
    }

    func testDetailUsedOnlyWhenOptedInAndDetailPresent() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: detail,
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: true)
        )

        XCTAssertEqual(content.title, "ExampleMed")
        XCTAssertEqual(content.body, "2 tablets")
    }

    func testOptInWithoutDetailStillFallsBackToGeneric() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: nil,
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: true)
        )

        XCTAssertEqual(content.title, "MedVault reminder")
        XCTAssertEqual(content.body, "A scheduled dose is due. Tap to view.")
    }

    func testDetailedOptInDefaultsOff() {
        XCTAssertFalse(NotificationPrivacyPreferences().detailedNotificationsEnabled)
    }

    func testUserInfoCarriesOnlyOccurrenceIDAndKind() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: detail,
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: true)
        )

        XCTAssertEqual(content.userInfo.count, 2)
        XCTAssertEqual(
            content.userInfo[NotificationUserInfoKey.occurrenceID] as? String,
            occurrenceID.uuidString
        )
        XCTAssertEqual(
            content.userInfo[NotificationUserInfoKey.kind] as? String,
            "doseDue"
        )
    }

    func testContentIsTimeSensitiveWithNoBadge() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue
        )

        XCTAssertEqual(content.interruptionLevel, .timeSensitive)
        XCTAssertNil(content.badge)
    }

    func testGenericRefillContentContainsNoMedicationIdentity() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .refillDue,
            detail: detail
        )

        XCTAssertEqual(content.title, "MedVault reminder")
        XCTAssertEqual(content.body, "A refill is due. Tap to view.")
        XCTAssertEqual(content.categoryIdentifier, NotificationCategoryID.refill)
        XCTAssertEqual(
            content.userInfo[NotificationUserInfoKey.kind] as? String,
            "refillDue"
        )
    }

    func testDoseCategoryActionsAreExactlySnoozeAndOpen() {
        let category = NotificationCategories.doseReminderCategory()

        XCTAssertEqual(category.identifier, NotificationCategoryID.doseReminder)
        XCTAssertEqual(
            category.actions.map(\.identifier),
            [NotificationActionID.snooze, NotificationActionID.open]
        )
        XCTAssertEqual(category.actions.map(\.title), ["Snooze", "Open MedVault"])

        let snoozeAction = category.actions[0]
        XCTAssertFalse(snoozeAction.options.contains(.authenticationRequired))
        XCTAssertFalse(snoozeAction.options.contains(.foreground))

        let openAction = category.actions[1]
        XCTAssertTrue(openAction.options.contains(.foreground))
    }

    func testRefillCategoryActionsAreOpenOnly() {
        let category = NotificationCategories.refillCategory()

        XCTAssertEqual(category.actions.map(\.identifier), [NotificationActionID.open])
    }

    func testNoCategoryActionLogsADose() {
        for category in NotificationCategories.allCategories {
            for action in category.actions {
                let combined = (action.identifier + action.title).lowercased()
                XCTAssertFalse(combined.contains("taken"), action.identifier)
                XCTAssertFalse(combined.contains("skip"), action.identifier)
                XCTAssertFalse(combined.contains("log"), action.identifier)
            }
        }
    }

    func testRequestIdentifiersContainNoMedicationIdentity() {
        XCTAssertEqual(
            NotificationRequestID.dose(occurrenceID: occurrenceID),
            "dose-\(occurrenceID.uuidString)"
        )
        XCTAssertEqual(
            NotificationRequestID.snooze(occurrenceID: occurrenceID, attempt: 2),
            "snooze-\(occurrenceID.uuidString)-2"
        )
    }
}
