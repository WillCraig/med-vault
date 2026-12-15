// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UserNotifications

@testable import MedVault

/// Security regression pins for SPEC §5 / issue #12: generic-by-default
/// notifications, Snooze(max 3) + Open actions only, and *no* dose
/// logging from notifications on any path.

private final class SecurityRecordingScheduler: NotificationRequestScheduling {
    private(set) var requests: [UNNotificationRequest] = []

    func add(_ request: UNNotificationRequest) async throws {
        requests.append(request)
    }
}

final class NotificationPrivacySecurityTests: XCTestCase {

    private let occurrenceID = UUID(uuidString: "11111111-2222-3333-4444-555555555555")!
    // Sentinel PHI that must never appear in default notifications.
    private let sentinelDetail = NotificationDetail(
        medicationName: "SentinelMedicationXYZ",
        doseText: "999 milligrams of SentinelMedicationXYZ"
    )

    func testDefaultContentNeverContainsMedicationNameOrDose() {
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: sentinelDetail
        )

        XCTAssertFalse(content.title.contains(sentinelDetail.medicationName))
        XCTAssertFalse(content.body.contains(sentinelDetail.medicationName))
        XCTAssertFalse(content.body.contains(sentinelDetail.doseText))
        XCTAssertFalse(content.body.contains("999"))
    }

    func testDetailedContentRequiresExplicitOptIn() {
        // Default preferences are the off state (SPEC §5).
        XCTAssertFalse(NotificationPrivacyPreferences().detailedNotificationsEnabled)

        let defaultContent = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: sentinelDetail
        )
        XCTAssertEqual(defaultContent.title, "MedVault reminder")

        // The one and only path to detailed content:
        let optedInContent = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue,
            detail: sentinelDetail,
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: true)
        )
        XCTAssertEqual(optedInContent.title, sentinelDetail.medicationName)
    }

    func testUserInfoContainsExactlyOccurrenceIDAndKindNeverPHI() {
        for preferences in [
            NotificationPrivacyPreferences(),
            NotificationPrivacyPreferences(detailedNotificationsEnabled: true),
        ] {
            let content = NotificationContentFactory.makeContent(
                occurrenceID: occurrenceID,
                kind: .doseDue,
                detail: sentinelDetail,
                preferences: preferences
            )

            XCTAssertEqual(Set(content.userInfo.keys.compactMap { $0 as? String }), ["occurrenceID", "kind"])
            for value in content.userInfo.values {
                let rendered = "\(value)"
                XCTAssertFalse(rendered.contains(sentinelDetail.medicationName))
                XCTAssertFalse(rendered.contains("999"))
            }
        }
    }

    func testCategoriesExposeNoDoseLoggingAction() {
        var identifiers: [String] = []
        for category in NotificationCategories.allCategories {
            for action in category.actions {
                identifiers.append(action.identifier)
                let haystack = (action.identifier + " " + action.title).lowercased()
                XCTAssertFalse(haystack.contains("taken"))
                XCTAssertFalse(haystack.contains("skip"))
                XCTAssertFalse(haystack.contains("log"))
            }
        }
        // The complete action vocabulary, pinned.
        XCTAssertEqual(
            Set(identifiers),
            [NotificationActionID.snooze, NotificationActionID.open]
        )
    }

    func testHandlerCannotLogDosesForAnyActionIdentifier() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = SecurityRecordingScheduler()
        let policy = SnoozePolicy(interval: 600, counter: counter, scheduler: scheduler)
        let handler = NotificationResponseHandler(snoozePolicy: policy)

        for action in [
            "taken", "skip", "medvault.taken", "medvault.skip", "logDose",
            UNNotificationDismissActionIdentifier,
        ] {
            let outcome = await handler.handle(NotificationResponsePayload(
                actionIdentifier: action,
                occurrenceID: occurrenceID,
                kind: .doseDue
            ))
            XCTAssertEqual(outcome, .ignored, action)
        }

        // No scheduling, no counting: the only possible effects were
        // snooze-or-open, and none fired.
        XCTAssertEqual(scheduler.requests.count, 0)
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 0)
    }

    func testSnoozeCapCannotBeExceededAcrossPolicyInstances() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = SecurityRecordingScheduler()

        // Repeatedly recreate the policy (as a relaunch would) over the
        // same counter store: total scheduled snoozes must stay ≤ 3.
        for _ in 0..<10 {
            let policy = SnoozePolicy(interval: 600, counter: counter, scheduler: scheduler)
            _ = try await policy.handleSnooze(occurrenceID: occurrenceID)
        }

        XCTAssertEqual(scheduler.requests.count, 3)
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 3)
    }

    func testSnoozeRequestsAreAlwaysGenericAndMinimal() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = SecurityRecordingScheduler()
        let policy = SnoozePolicy(interval: 600, counter: counter, scheduler: scheduler)

        _ = try await policy.handleSnooze(occurrenceID: occurrenceID)

        let request = try XCTUnwrap(scheduler.requests.first)
        XCTAssertEqual(request.content.title, "MedVault reminder")
        XCTAssertEqual(request.content.body, "A scheduled dose is due. Tap to view.")
        XCTAssertEqual(request.content.userInfo.count, 2)
        XCTAssertFalse(request.identifier.contains(sentinelDetail.medicationName))
        XCTAssertNil(request.content.badge)
        XCTAssertEqual(request.content.interruptionLevel, .timeSensitive)
    }

    func testNotificationBudgetConstantUnchanged() {
        XCTAssertLessThanOrEqual(SchedulerInfo.localNotificationRequestBudget, 56)
    }
}
