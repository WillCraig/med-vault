// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UserNotifications

@testable import MedVault

/// Security regression pins for issue #6 (SPEC §5 budget): the planner
/// and reconciler must never exceed 56 pending requests (≤48 dose +
/// ≤8 reserve) for any inputs, and reconciled requests must stay
/// generic-by-default.

@MainActor
private final class SecurityFakeCenter: NotificationCenterAccess {
    private(set) var pendingByID: [String: UNNotificationRequest] = [:]
    private(set) var registeredCategories: Set<UNNotificationCategory> = []

    func add(_ request: UNNotificationRequest) async throws {
        pendingByID[request.identifier] = request
    }

    func pendingRequestIdentifiers() async -> [String] {
        Array(pendingByID.keys)
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) async {
        for identifier in identifiers {
            pendingByID.removeValue(forKey: identifier)
        }
    }

    func registerCategories(_ categories: Set<UNNotificationCategory>) {
        registeredCategories = categories
    }
}

@MainActor
final class NotificationSchedulerBudgetSecurityTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func uuid(_ n: Int) -> UUID {
        Self.uuidStatic(n)
    }

    private static func uuidStatic(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    /// Deterministic pseudo-random generator (LCG) — no wall-clock or
    /// system randomness, so the test is reproducible everywhere.
    private struct LCG {
        var state: UInt64
        mutating func next(upTo bound: Int) -> Int {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Int((state >> 33) % UInt64(bound))
        }
    }

    private static func fuzzInputs(seed: UInt64, count: Int, now: Date) -> NotificationPlanInputs {
        var rng = LCG(state: seed)
        var inputs: [NotificationProjectionInput] = []
        var snoozes: [SnoozeProjection] = []
        for i in 0..<count {
            let fireDate = now.addingTimeInterval(TimeInterval(rng.next(upTo: 7200 + 1)))
            switch rng.next(upTo: 4) {
            case 0:
                inputs.append(NotificationProjectionInput(
                    occurrenceID: uuidStatic(i + 1), kind: .dose, stability: .materializedOneOff,
                    trigger: .oneOff(fireDate: fireDate), detail: nil
                ))
            case 1:
                inputs.append(NotificationProjectionInput(
                    occurrenceID: uuidStatic(i + 1), kind: .refill, stability: .materializedOneOff,
                    trigger: .oneOff(fireDate: fireDate), detail: nil
                ))
            case 2:
                inputs.append(NotificationProjectionInput(
                    occurrenceID: uuidStatic(i + 1), kind: .dose, stability: .stableRepeating,
                    trigger: .repeatingCalendar(CalendarTriggerSpec(
                        hour: rng.next(upTo: 24), minute: rng.next(upTo: 60), repeats: true
                    )),
                    detail: nil
                ))
            default:
                snoozes.append(SnoozeProjection(
                    occurrenceID: uuidStatic(i + 1), attempt: 1 + rng.next(upTo: 3),
                    fireDate: fireDate
                ))
            }
        }
        return NotificationPlanInputs(doseAndRefill: inputs, activeSnoozes: snoozes)
    }

    func testPlannerNeverExceedsBudgetAcrossFuzzedInputs() {
        for seed: UInt64 in [1, 42, 1337, 987_654_321] {
            let inputs = Self.fuzzInputs(seed: seed, count: 300, now: now)
            let plan = NotificationPlanner.plan(inputs: inputs, now: now)

            XCTAssertLessThanOrEqual(plan.audit.doseCount, 48, "seed \(seed)")
            XCTAssertLessThanOrEqual(plan.audit.reserveCount, 8, "seed \(seed)")
            XCTAssertLessThanOrEqual(plan.audit.totalCount, 56, "seed \(seed)")
            XCTAssertTrue(plan.audit.isWithinBudget, "seed \(seed)")
            XCTAssertEqual(plan.specifications.count, plan.audit.totalCount, "seed \(seed)")
        }
    }

    func testReconcilerPendingSetNeverExceedsBudget() async throws {
        for seed: UInt64 in [7, 99] {
            let center = SecurityFakeCenter()
            let fuzzNow = now
            let reconciler = NotificationReconciler(
                center: center,
                inputsProvider: { Self.fuzzInputs(seed: seed, count: 300, now: fuzzNow) },
                canReconcile: { true },
                now: { [now] in now }
            )

            _ = try await reconciler.reconcile(trigger: .vaultUnlocked)
            XCTAssertLessThanOrEqual(center.pendingByID.count, 56, "seed \(seed)")

            _ = try await reconciler.reconcile(trigger: .doseLogged)
            XCTAssertLessThanOrEqual(center.pendingByID.count, 56, "seed \(seed) repeat")
        }
    }

    func testReconciledRequestsAreGenericByDefault() async throws {
        let center = SecurityFakeCenter()
        let sentinel = NotificationDetail(
            medicationName: "SentinelMedicationXYZ",
            doseText: "999 milligrams of SentinelMedicationXYZ"
        )
        let input = NotificationProjectionInput(
            occurrenceID: uuid(1), kind: .dose, stability: .materializedOneOff,
            trigger: .oneOff(fireDate: now.addingTimeInterval(3600)),
            detail: sentinel
        )
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: { NotificationPlanInputs(doseAndRefill: [input]) },
            canReconcile: { true },
            now: { [now] in now }
        )

        _ = try await reconciler.reconcile(trigger: .vaultUnlocked)

        let request = try XCTUnwrap(center.pendingByID.values.first)
        XCTAssertEqual(request.content.title, "MedVault reminder")
        XCTAssertFalse(request.content.body.contains("SentinelMedicationXYZ"))
        XCTAssertFalse(request.content.body.contains("999"))
        XCTAssertFalse(request.identifier.contains("Sentinel"))
        for value in request.content.userInfo.values {
            XCTAssertFalse("\(value)".contains("SentinelMedicationXYZ"))
        }
    }

    func testRegisteredCategoriesExposeNoDoseLogging() async throws {
        let center = SecurityFakeCenter()
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: { NotificationPlanInputs() },
            canReconcile: { true },
            now: { [now] in now }
        )

        _ = try await reconciler.reconcile(trigger: .appBecameActive)

        XCTAssertEqual(center.registeredCategories.count, 2)
        for category in center.registeredCategories {
            for action in category.actions {
                let haystack = (action.identifier + " " + action.title).lowercased()
                XCTAssertFalse(haystack.contains("taken"))
                XCTAssertFalse(haystack.contains("skip"))
                XCTAssertFalse(haystack.contains("log"))
            }
        }
    }

    func testLockedReconcileNeverTouchesCenterOrInputs() async throws {
        let center = SecurityFakeCenter()
        var providerCalls = 0
        let reconciler = NotificationReconciler(
            center: center,
            inputsProvider: {
                providerCalls += 1
                return NotificationPlanInputs()
            },
            canReconcile: { false },
            now: { [now] in now }
        )

        let audit = try await reconciler.reconcile(trigger: .vaultUnlocked)

        XCTAssertFalse(audit.didRun)
        XCTAssertEqual(providerCalls, 0)
        XCTAssertTrue(center.pendingByID.isEmpty)
        XCTAssertTrue(center.registeredCategories.isEmpty)
    }
}
