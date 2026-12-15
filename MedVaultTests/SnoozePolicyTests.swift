// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import XCTest
import UserNotifications

@testable import MedVault

/// Recording scheduler fake. Optionally fails like the system center can.
final class RecordingNotificationScheduler: NotificationRequestScheduling {
    enum FakeError: Error {
        case addFailed
    }

    var errorToThrow: Error?
    private(set) var requests: [UNNotificationRequest] = []

    func add(_ request: UNNotificationRequest) async throws {
        if let errorToThrow {
            throw errorToThrow
        }
        requests.append(request)
    }
}

final class SnoozePolicyTests: XCTestCase {

    private let occurrenceID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)
    private let interval: TimeInterval = 600

    private func makePolicy(
        counter: OccurrenceSnoozeCounting,
        scheduler: NotificationRequestScheduling
    ) -> SnoozePolicy {
        SnoozePolicy(
            interval: interval,
            counter: counter,
            scheduler: scheduler,
            now: { [fixedNow] in fixedNow }
        )
    }

    func testSnoozeSchedulesGenericRequestWithInjectedInterval() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let policy = makePolicy(counter: counter, scheduler: scheduler)

        let decision = try await policy.handleSnooze(occurrenceID: occurrenceID)

        XCTAssertEqual(
            decision,
            .snoozeScheduled(
                occurrenceID: occurrenceID,
                attempt: 1,
                fireDate: fixedNow.addingTimeInterval(interval)
            )
        )
        XCTAssertEqual(scheduler.requests.count, 1)

        let request = scheduler.requests[0]
        XCTAssertEqual(
            request.identifier,
            NotificationRequestID.snooze(occurrenceID: occurrenceID, attempt: 1)
        )
        // Snoozed content is always generic: no detail input exists here.
        XCTAssertEqual(request.content.title, "MedVault reminder")
        XCTAssertEqual(request.content.body, "A scheduled dose is due. Tap to view.")
        XCTAssertEqual(request.content.userInfo.count, 2)

        let trigger = try XCTUnwrap(
            request.trigger as? UNTimeIntervalNotificationTrigger
        )
        XCTAssertEqual(trigger.timeInterval, interval)
        XCTAssertFalse(trigger.repeats)
    }

    func testSnoozeCapIsThreePerOccurrence() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let policy = makePolicy(counter: counter, scheduler: scheduler)

        for attempt in 1...3 {
            let decision = try await policy.handleSnooze(occurrenceID: occurrenceID)
            XCTAssertEqual(
                decision,
                .snoozeScheduled(
                    occurrenceID: occurrenceID,
                    attempt: attempt,
                    fireDate: fixedNow.addingTimeInterval(interval)
                )
            )
        }

        let fourth = try await policy.handleSnooze(occurrenceID: occurrenceID)
        XCTAssertEqual(fourth, .exhausted(occurrenceID: occurrenceID))
        XCTAssertEqual(scheduler.requests.count, 3)
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 3)
    }

    func testCapIsPerOccurrence() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let policy = makePolicy(counter: counter, scheduler: scheduler)
        let otherID = UUID(uuidString: "12345678-1234-1234-1234-123456789ABC")!

        _ = try await policy.handleSnooze(occurrenceID: occurrenceID)
        _ = try await policy.handleSnooze(occurrenceID: occurrenceID)
        _ = try await policy.handleSnooze(occurrenceID: occurrenceID)
        let exhaustedDecision = try await policy.handleSnooze(occurrenceID: occurrenceID)
        XCTAssertEqual(exhaustedDecision, .exhausted(occurrenceID: occurrenceID))

        let otherDecision = try await policy.handleSnooze(occurrenceID: otherID)
        XCTAssertEqual(
            otherDecision,
            .snoozeScheduled(
                occurrenceID: otherID,
                attempt: 1,
                fireDate: fixedNow.addingTimeInterval(interval)
            )
        )
    }

    func testCapSurvivesPolicyRecreationWhenCounterPersists() async throws {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()

        let firstPolicy = makePolicy(counter: counter, scheduler: scheduler)
        _ = try await firstPolicy.handleSnooze(occurrenceID: occurrenceID)
        _ = try await firstPolicy.handleSnooze(occurrenceID: occurrenceID)
        _ = try await firstPolicy.handleSnooze(occurrenceID: occurrenceID)

        // A fresh policy over the same (vault-backed in production)
        // counter must not reset the cap.
        let recreatedPolicy = makePolicy(counter: counter, scheduler: scheduler)
        let decision = try await recreatedPolicy.handleSnooze(occurrenceID: occurrenceID)

        XCTAssertEqual(decision, .exhausted(occurrenceID: occurrenceID))
        XCTAssertEqual(scheduler.requests.count, 3)
    }

    func testSchedulingFailurePropagatesAndConsumesAttempt() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        scheduler.errorToThrow = RecordingNotificationScheduler.FakeError.addFailed
        let policy = makePolicy(counter: counter, scheduler: scheduler)

        do {
            _ = try await policy.handleSnooze(occurrenceID: occurrenceID)
            XCTFail("Expected scheduling failure to propagate")
        } catch {
            // Expected.
        }

        XCTAssertEqual(scheduler.requests.count, 0)
        // Fail closed toward fewer snoozes: the attempt stays consumed.
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 1)
    }

    func testMaxSnoozesConstantMatchesSpec() {
        XCTAssertEqual(SnoozePolicy.maxSnoozesPerOccurrence, 3)
    }
}

final class NotificationResponseHandlerTests: XCTestCase {

    private let occurrenceID = UUID(uuidString: "AAAAAAAA-BBBB-CCCC-DDDD-EEEEEEEEEEEE")!
    private let fixedNow = Date(timeIntervalSince1970: 1_700_000_000)

    private func makeHandler(
        counter: OccurrenceSnoozeCounting,
        scheduler: NotificationRequestScheduling
    ) -> NotificationResponseHandler {
        let policy = SnoozePolicy(
            interval: 600,
            counter: counter,
            scheduler: scheduler,
            now: { [fixedNow] in fixedNow }
        )
        return NotificationResponseHandler(snoozePolicy: policy)
    }

    private func payload(
        action: String,
        occurrenceID: UUID?,
        kind: NotificationKind? = .doseDue
    ) -> NotificationResponsePayload {
        NotificationResponsePayload(
            actionIdentifier: action,
            occurrenceID: occurrenceID,
            kind: kind
        )
    }

    func testSnoozeActionSnoozesDosePayload() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        let outcome = await handler.handle(
            payload(action: NotificationActionID.snooze, occurrenceID: occurrenceID)
        )

        XCTAssertEqual(
            outcome,
            .snooze(.snoozeScheduled(
                occurrenceID: occurrenceID,
                attempt: 1,
                fireDate: fixedNow.addingTimeInterval(600)
            ))
        )
        XCTAssertEqual(scheduler.requests.count, 1)
    }

    func testOpenActionOpensAppWithoutSideEffects() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        let outcome = await handler.handle(
            payload(action: NotificationActionID.open, occurrenceID: occurrenceID)
        )

        XCTAssertEqual(outcome, .openApp(occurrenceID: occurrenceID))
        XCTAssertEqual(scheduler.requests.count, 0)
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 0)
    }

    func testDefaultTapOpensApp() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        let outcome = await handler.handle(
            payload(action: UNNotificationDefaultActionIdentifier, occurrenceID: occurrenceID)
        )

        XCTAssertEqual(outcome, .openApp(occurrenceID: occurrenceID))
    }

    func testDoseLoggingActionIdentifiersAreIgnoredWithNoSideEffects() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        for action in ["taken", "skip", "medvault.taken", "medvault.skip", "logDose"] {
            let outcome = await handler.handle(
                payload(action: action, occurrenceID: occurrenceID)
            )
            XCTAssertEqual(outcome, .ignored, action)
        }

        XCTAssertEqual(scheduler.requests.count, 0)
        XCTAssertEqual(counter.snoozeCount(for: occurrenceID), 0)
    }

    func testSnoozeWithoutValidPayloadIsIgnored() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        // Missing occurrence ID.
        let missingIDOutcome = await handler.handle(
            payload(action: NotificationActionID.snooze, occurrenceID: nil)
        )
        XCTAssertEqual(missingIDOutcome, .ignored)
        // Refill payloads have no occurrence to snooze.
        let refillOutcome = await handler.handle(
            payload(action: NotificationActionID.snooze, occurrenceID: occurrenceID, kind: .refillDue)
        )
        XCTAssertEqual(refillOutcome, .ignored)
        // Unknown kind.
        let unknownKindOutcome = await handler.handle(
            payload(action: NotificationActionID.snooze, occurrenceID: occurrenceID, kind: nil)
        )
        XCTAssertEqual(unknownKindOutcome, .ignored)

        XCTAssertEqual(scheduler.requests.count, 0)
    }

    func testDismissActionIsIgnored() async {
        let counter = InMemorySnoozeCounter()
        let scheduler = RecordingNotificationScheduler()
        let handler = makeHandler(counter: counter, scheduler: scheduler)

        let outcome = await handler.handle(
            payload(action: UNNotificationDismissActionIdentifier, occurrenceID: occurrenceID)
        )

        XCTAssertEqual(outcome, .ignored)
        XCTAssertEqual(scheduler.requests.count, 0)
    }
}
