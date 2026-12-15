// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest

@testable import MedVault

final class NotificationPlannerTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_700_000_000)

    private func uuid(_ n: Int) -> UUID {
        UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))!
    }

    private func doseOneOff(_ n: Int, fireDate: Date) -> NotificationProjectionInput {
        NotificationProjectionInput(
            occurrenceID: uuid(n),
            kind: .dose,
            stability: .materializedOneOff,
            trigger: .oneOff(fireDate: fireDate),
            detail: nil
        )
    }

    private func doseRepeating(_ n: Int, hour: Int) -> NotificationProjectionInput {
        NotificationProjectionInput(
            occurrenceID: uuid(n),
            kind: .dose,
            stability: .stableRepeating,
            trigger: .repeatingCalendar(CalendarTriggerSpec(
                hour: hour, minute: 0, second: 0, repeats: true
            )),
            detail: nil
        )
    }

    private func refillOneOff(_ n: Int, fireDate: Date) -> NotificationProjectionInput {
        NotificationProjectionInput(
            occurrenceID: uuid(n),
            kind: .refill,
            stability: .materializedOneOff,
            trigger: .oneOff(fireDate: fireDate),
            detail: nil
        )
    }

    func testStableRepeatingAndMaterializedOneOffAreAccepted() {
        let inputs = NotificationPlanInputs(doseAndRefill: [
            doseRepeating(1, hour: 8),
            doseOneOff(2, fireDate: now.addingTimeInterval(3600)),
        ])

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.specifications.count, 2)
        XCTAssertEqual(plan.audit.doseCount, 2)
        XCTAssertEqual(plan.audit.skippedInvalidCount, 0)
        XCTAssertTrue(plan.audit.isWithinBudget)
    }

    func testStabilityTriggerMismatchIsSkippedAndCounted() {
        let stableOneOff = NotificationProjectionInput(
            occurrenceID: uuid(1), kind: .dose, stability: .stableRepeating,
            trigger: .oneOff(fireDate: now.addingTimeInterval(3600)), detail: nil
        )
        let materializedRepeating = NotificationProjectionInput(
            occurrenceID: uuid(2), kind: .dose, stability: .materializedOneOff,
            trigger: .repeatingCalendar(CalendarTriggerSpec(hour: 8, minute: 0, repeats: true)),
            detail: nil
        )
        let nonRepeatingCalendar = NotificationProjectionInput(
            occurrenceID: uuid(3), kind: .dose, stability: .stableRepeating,
            trigger: .repeatingCalendar(CalendarTriggerSpec(hour: 8, minute: 0, repeats: false)),
            detail: nil
        )
        let repeatingRefill = NotificationProjectionInput(
            occurrenceID: uuid(4), kind: .refill, stability: .stableRepeating,
            trigger: .repeatingCalendar(CalendarTriggerSpec(hour: 8, minute: 0, repeats: true)),
            detail: nil
        )

        let plan = NotificationPlanner.plan(
            inputs: NotificationPlanInputs(doseAndRefill: [
                stableOneOff, materializedRepeating, nonRepeatingCalendar, repeatingRefill,
            ]),
            now: now
        )

        XCTAssertEqual(plan.specifications.count, 0)
        XCTAssertEqual(plan.audit.skippedInvalidCount, 4)
    }

    func testPastOneOffsAreDropped() {
        let inputs = NotificationPlanInputs(
            doseAndRefill: [doseOneOff(1, fireDate: now.addingTimeInterval(-60))],
            activeSnoozes: [SnoozeProjection(
                occurrenceID: uuid(2), attempt: 1, fireDate: now.addingTimeInterval(-10)
            )]
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.specifications.count, 0)
        XCTAssertEqual(plan.audit.skippedInvalidCount, 2)
    }

    func testDoseBudgetCapsAt48AndCountsDropped() {
        let inputs = NotificationPlanInputs(
            doseAndRefill: (1...60).map { doseOneOff($0, fireDate: now.addingTimeInterval(TimeInterval($0 * 60))) }
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.audit.doseCount, 48)
        XCTAssertEqual(plan.audit.droppedDoseCount, 12)
        XCTAssertEqual(plan.specifications.count, 48)
        XCTAssertTrue(plan.audit.isWithinBudget)
    }

    func testDoseOverflowKeepsEarliestFireDates() {
        // 50 one-offs; the two latest must be the dropped ones.
        let inputs = NotificationPlanInputs(
            doseAndRefill: (1...50).map { doseOneOff($0, fireDate: now.addingTimeInterval(TimeInterval($0 * 60))) }
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)
        let keptIDs = Set(plan.specifications.map(\.occurrenceID))

        XCTAssertFalse(keptIDs.contains(uuid(49)))
        XCTAssertFalse(keptIDs.contains(uuid(50)))
        XCTAssertTrue(keptIDs.contains(uuid(1)))
    }

    func testReserveBudgetCapsAt8AcrossRefillAndSnooze() {
        var doseAndRefill = (1...48).map { doseOneOff($0, fireDate: now.addingTimeInterval(3600)) }
        doseAndRefill += (101...110).map { refillOneOff($0, fireDate: now.addingTimeInterval(7200)) }
        let snoozes = (201...204).map {
            SnoozeProjection(occurrenceID: uuid($0), attempt: 1, fireDate: now.addingTimeInterval(300))
        }

        let plan = NotificationPlanner.plan(
            inputs: NotificationPlanInputs(doseAndRefill: doseAndRefill, activeSnoozes: snoozes),
            now: now
        )

        XCTAssertEqual(plan.audit.doseCount, 48)
        XCTAssertEqual(plan.audit.reserveCount, 8)
        XCTAssertEqual(plan.audit.totalCount, 56)
        XCTAssertTrue(plan.audit.isWithinBudget)
        // Snoozes fire soonest (+300s) and refill inputs at +7200s:
        // earliest-first reserve priority keeps all 4 snoozes + 4 refills.
        let keptKinds = plan.specifications.map(\.kind)
        XCTAssertEqual(keptKinds.filter { $0 == .snooze }.count, 4)
        XCTAssertEqual(keptKinds.filter { $0 == .refill }.count, 4)
        XCTAssertEqual(plan.audit.droppedReserveCount, 6)
    }

    func testTotalNeverExceeds56() {
        let inputs = NotificationPlanInputs(
            doseAndRefill: (1...100).map { refillOneOff($0, fireDate: now.addingTimeInterval(3600)) }
                + (201...260).map { doseOneOff($0, fireDate: now.addingTimeInterval(3600)) },
            activeSnoozes: (301...320).map {
                SnoozeProjection(occurrenceID: uuid($0), attempt: 1, fireDate: now.addingTimeInterval(600))
            }
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertLessThanOrEqual(plan.audit.totalCount, 56)
        XCTAssertLessThanOrEqual(plan.audit.doseCount, 48)
        XCTAssertLessThanOrEqual(plan.audit.reserveCount, 8)
    }

    func testInputOrderDoesNotAffectPlan() {
        let forward = (1...30).map { doseOneOff($0, fireDate: now.addingTimeInterval(TimeInterval($0 * 120))) }
        let reversed = Array(forward.reversed())

        let planA = NotificationPlanner.plan(
            inputs: NotificationPlanInputs(doseAndRefill: forward), now: now
        )
        let planB = NotificationPlanner.plan(
            inputs: NotificationPlanInputs(doseAndRefill: reversed), now: now
        )

        XCTAssertEqual(planA, planB)
    }

    func testDuplicateOccurrencesAreDeduplicated() {
        let duplicate = doseOneOff(1, fireDate: now.addingTimeInterval(3600))
        let inputs = NotificationPlanInputs(doseAndRefill: [duplicate, duplicate])

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.specifications.count, 1)
        XCTAssertEqual(plan.audit.skippedInvalidCount, 1)
    }

    func testSnoozeAttemptsBeyondCapAreSkipped() {
        let inputs = NotificationPlanInputs(
            activeSnoozes: [
                SnoozeProjection(occurrenceID: uuid(1), attempt: 3, fireDate: now.addingTimeInterval(600)),
                SnoozeProjection(occurrenceID: uuid(2), attempt: 4, fireDate: now.addingTimeInterval(600)),
                SnoozeProjection(occurrenceID: uuid(3), attempt: 0, fireDate: now.addingTimeInterval(600)),
            ]
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.specifications.count, 1)
        XCTAssertEqual(plan.specifications[0].requestID, NotificationRequestID.snooze(occurrenceID: uuid(1), attempt: 3))
        XCTAssertEqual(plan.audit.skippedInvalidCount, 2)
    }

    func testRequestIdentifiersByKind() {
        let inputs = NotificationPlanInputs(
            doseAndRefill: [
                doseOneOff(1, fireDate: now.addingTimeInterval(3600)),
                refillOneOff(2, fireDate: now.addingTimeInterval(3600)),
            ],
            activeSnoozes: [
                SnoozeProjection(occurrenceID: uuid(3), attempt: 2, fireDate: now.addingTimeInterval(600)),
            ]
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)
        let ids = Set(plan.specifications.map(\.requestID))

        XCTAssertEqual(ids, [
            NotificationRequestID.dose(occurrenceID: uuid(1)),
            NotificationRequestID.refill(occurrenceID: uuid(2)),
            NotificationRequestID.snooze(occurrenceID: uuid(3), attempt: 2),
        ])
    }

    func testRepeatingDoseOverflowKeepsEarliestTimesOfDay() {
        let inputs = NotificationPlanInputs(
            doseAndRefill: (0...49).map { doseRepeating($0 + 1, hour: $0 % 24) }
        )

        let plan = NotificationPlanner.plan(inputs: inputs, now: now)

        XCTAssertEqual(plan.audit.doseCount, 48)
        XCTAssertTrue(plan.audit.isWithinBudget)
    }

    func testBudgetConstantsMatchSpec() {
        XCTAssertEqual(NotificationBudget.hardMaximum, 56)
        XCTAssertEqual(NotificationBudget.maxDoseRequests, 48)
        XCTAssertEqual(NotificationBudget.maxReserveRequests, 8)
        XCTAssertEqual(
            NotificationBudget.maxDoseRequests + NotificationBudget.maxReserveRequests,
            NotificationBudget.hardMaximum
        )
    }
}
