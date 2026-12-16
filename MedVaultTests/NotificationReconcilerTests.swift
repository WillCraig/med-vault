// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UserNotifications

@testable import MedVault

/// Fake system center maintaining a pending-request set like the real one.
final class FakeNotificationCenter: NotificationCenterAccess {
    private(set) var pendingByID: [String: UNNotificationRequest] = [:]
    private(set) var addedRequests: [UNNotificationRequest] = []
    private(set) var removedIdentifierBatches: [[String]] = []
    private(set) var registeredCategoryIDs: Set<String> = []

    func seedPending(_ request: UNNotificationRequest) {
        pendingByID[request.identifier] = request
    }

    var pendingIdentifiers: [String] {
        Array(pendingByID.keys)
    }

    func add(_ request: UNNotificationRequest) async throws {
        addedRequests.append(request)
        pendingByID[request.identifier] = request
    }

    func pendingRequestIdentifiers() async -> [String] {
        pendingIdentifiers
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) async {
        removedIdentifierBatches.append(identifiers)
        for identifier in identifiers {
            pendingByID.removeValue(forKey: identifier)
        }
    }

    func registerCategories(_ categories: Set<UNNotificationCategory>) {
        registeredCategoryIDs = Set(categories.map(\.identifier))
    }

    func resetRecorders() {
        addedRequests = []
        removedIdentifierBatches = []
    }
}

@MainActor
final class NotificationReconcilerTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func doseInput(_ n: Int, fireDate: Date) -> NotificationProjectionInput {
        NotificationProjectionInput(
            occurrenceID: uuid(n), kind: .dose, stability: .materializedOneOff,
            trigger: .oneOff(fireDate: fireDate), detail: nil
        )
    }

    private func makeReconciler(
        center: FakeNotificationCenter,
        inputs: NotificationPlanInputs,
        preferences: NotificationPrivacyPreferences = NotificationPrivacyPreferences(),
        onAudit: @escaping (ReconcileAudit) -> Void = { _ in }
    ) -> NotificationReconciler {
        NotificationReconciler(
            center: center,
            inputsProvider: { inputs },
            preferences: preferences,
            canReconcile: { true },
            now: { [now] in now },
            onAudit: onAudit
        )
    }

    func testReconcileSchedulesDesiredAndCancelsStale() async throws {
        let center = FakeNotificationCenter()
        let stale = UNNotificationRequest(
            identifier: "dose-\(uuid(99).uuidString)",
            content: UNMutableNotificationContent(),
            trigger: nil
        )
        center.seedPending(stale)

        var audits: [ReconcileAudit] = []
        let reconciler = makeReconciler(
            center: center,
            inputs: NotificationPlanInputs(doseAndRefill: [
                doseInput(1, fireDate: now.addingTimeInterval(3600)),
                doseInput(2, fireDate: now.addingTimeInterval(7200)),
            ]),
            onAudit: { audits.append($0) }
        )

        let audit = try await reconciler.reconcile(trigger: .vaultUnlocked)

        XCTAssertTrue(audit.didRun)
        XCTAssertEqual(audit.trigger, .vaultUnlocked)
        XCTAssertEqual(audit.pendingBefore, 1)
        XCTAssertEqual(audit.scheduledCount, 2)
        XCTAssertEqual(audit.cancelledCount, 1)
        XCTAssertFalse(center.pendingIdentifiers.contains(stale.identifier))
        XCTAssertEqual(center.pendingIdentifiers.count, 2)
        XCTAssertEqual(audits.count, 1)
        XCTAssertEqual(audits.first, audit)
    }

    func testReconcileRegistersCategories() async throws {
        let center = FakeNotificationCenter()
        let reconciler = makeReconciler(center: center, inputs: NotificationPlanInputs())

        _ = try await reconciler.reconcile(trigger: .appBecameActive)

        XCTAssertEqual(
            center.registeredCategoryIDs,
            [NotificationCategoryID.doseReminder, NotificationCategoryID.refill]
        )
    }

    func testSecondReconcileWithSameInputsIsNoOp() async throws {
        let center = FakeNotificationCenter()
        let reconciler = makeReconciler(
            center: center,
            inputs: NotificationPlanInputs(doseAndRefill: [
                doseInput(1, fireDate: now.addingTimeInterval(3600)),
            ])
        )

        _ = try await reconciler.reconcile(trigger: .vaultUnlocked)
        center.resetRecorders()

        let secondAudit = try await reconciler.reconcile(trigger: .scheduleEdited)

        XCTAssertEqual(secondAudit.scheduledCount, 0)
        XCTAssertEqual(secondAudit.cancelledCount, 0)
        XCTAssertEqual(center.addedRequests.count, 0)
        XCTAssertTrue(center.removedIdentifierBatches.isEmpty)
        XCTAssertEqual(center.pendingIdentifiers.count, 1)
    }

    func testScheduleChangeReplacesNeverDuplicates() async throws {
        let center = FakeNotificationCenter()
        var inputs = NotificationPlanInputs(doseAndRefill: [
            doseInput(1, fireDate: now.addingTimeInterval(3600)),
        ])
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: { inputs },
            canReconcile: { true },
            now: { [now] in now }
        )

        _ = try await reconciler.reconcile(trigger: .vaultUnlocked)
        center.resetRecorders()

        // Same occurrence, edited fire date -> cancel + re-add same ID.
        inputs = NotificationPlanInputs(doseAndRefill: [
            doseInput(1, fireDate: now.addingTimeInterval(5400)),
        ])
        let audit = try await reconciler.reconcile(trigger: .scheduleEdited)

        XCTAssertEqual(audit.scheduledCount, 1)
        XCTAssertEqual(audit.cancelledCount, 1)
        XCTAssertEqual(center.addedRequests.count, 1)
        XCTAssertEqual(center.pendingIdentifiers.count, 1)
        let trigger = try XCTUnwrap(
            center.addedRequests[0].trigger as? UNTimeIntervalNotificationTrigger
        )
        XCTAssertEqual(trigger.timeInterval, 5400, accuracy: 1)
    }

    func testDeletingMedicationCancelsItsRequests() async throws {
        let center = FakeNotificationCenter()
        var inputs = NotificationPlanInputs(doseAndRefill: [
            doseInput(1, fireDate: now.addingTimeInterval(3600)),
            doseInput(2, fireDate: now.addingTimeInterval(3600)),
        ])
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: { inputs },
            canReconcile: { true },
            now: { [now] in now }
        )

        _ = try await reconciler.reconcile(trigger: .vaultUnlocked)
        XCTAssertEqual(center.pendingIdentifiers.count, 2)

        inputs = NotificationPlanInputs(doseAndRefill: [
            doseInput(1, fireDate: now.addingTimeInterval(3600)),
        ])
        let audit = try await reconciler.reconcile(trigger: .scheduleEdited)

        XCTAssertEqual(audit.cancelledCount, 1)
        XCTAssertEqual(audit.scheduledCount, 0)
        XCTAssertEqual(center.pendingIdentifiers, [NotificationRequestID.dose(occurrenceID: uuid(1))])
    }

    func testLockedReconcileIsNoOpAndNeverReadsInputs() async throws {
        let center = FakeNotificationCenter()
        var providerCallCount = 0
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: {
                providerCallCount += 1
                return NotificationPlanInputs()
            },
            canReconcile: { false },
            now: { [now] in now }
        )

        let audit = try await reconciler.reconcile(trigger: .timeZoneChanged)

        XCTAssertFalse(audit.didRun)
        XCTAssertEqual(providerCallCount, 0)
        XCTAssertEqual(center.addedRequests.count, 0)
    }

    func testRepeatingSpecConvertsToCalendarTrigger() async throws {
        let center = FakeNotificationCenter()
        let input = NotificationProjectionInput(
            occurrenceID: uuid(1), kind: .dose, stability: .stableRepeating,
            trigger: .repeatingCalendar(CalendarTriggerSpec(
                hour: 8, minute: 30, second: 0, weekday: 2, repeats: true
            )),
            detail: nil
        )
        let reconciler = makeReconciler(
            center: center,
            inputs: NotificationPlanInputs(doseAndRefill: [input])
        )

        _ = try await reconciler.reconcile(trigger: .vaultUnlocked)

        let trigger = try XCTUnwrap(center.addedRequests[0].trigger as? UNCalendarNotificationTrigger)
        XCTAssertTrue(trigger.repeats)
        XCTAssertEqual(trigger.dateComponents.hour, 8)
        XCTAssertEqual(trigger.dateComponents.minute, 30)
        XCTAssertEqual(trigger.dateComponents.weekday, 2)
    }

    func testContentFollowsPrivacyPreferencesThroughReconcile() async throws {
        let detail = NotificationDetail(medicationName: "ExampleMed", doseText: "2 tablets")
        var input = doseInput(1, fireDate: now.addingTimeInterval(3600))
        input.detail = detail

        // Default preferences: generic even though a detail was supplied.
        let genericCenter = FakeNotificationCenter()
        let genericReconciler = makeReconciler(
            center: genericCenter,
            inputs: NotificationPlanInputs(doseAndRefill: [input])
        )
        _ = try await genericReconciler.reconcile(trigger: .vaultUnlocked)
        XCTAssertEqual(genericCenter.addedRequests[0].content.title, "MedVault reminder")
        XCTAssertEqual(
            genericCenter.addedRequests[0].content.body,
            "A scheduled dose is due. Tap to view."
        )

        // Opted in: detailed.
        let detailedCenter = FakeNotificationCenter()
        let detailedReconciler = makeReconciler(
            center: detailedCenter,
            inputs: NotificationPlanInputs(doseAndRefill: [input]),
            preferences: NotificationPrivacyPreferences(detailedNotificationsEnabled: true)
        )
        _ = try await detailedReconciler.reconcile(trigger: .vaultUnlocked)
        XCTAssertEqual(detailedCenter.addedRequests[0].content.title, "ExampleMed")
    }

    func testPendingCountNeverExceedsBudgetWithBloatedInput() async throws {
        let center = FakeNotificationCenter()
        // Pre-seed an over-budget stale pending set (as if an older build
        // scheduled badly): reconcile must end at ≤56.
        for n in 1000..<1064 {
            center.seedPending(UNNotificationRequest(
                identifier: "stale-\(n)",
                content: UNMutableNotificationContent(),
                trigger: nil
            ))
        }
        let reconciler = makeReconciler(
            center: center,
            inputs: NotificationPlanInputs(
                doseAndRefill: (1...80).map { doseInput($0, fireDate: now.addingTimeInterval(3600)) }
            )
        )

        let audit = try await reconciler.reconcile(trigger: .appBecameActive)

        XCTAssertEqual(audit.plan.audit.totalCount, 48)
        XCTAssertLessThanOrEqual(center.pendingIdentifiers.count, 56)
        XCTAssertEqual(center.pendingIdentifiers.count, 48)
    }
}
