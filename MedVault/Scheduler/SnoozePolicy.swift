// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import UserNotifications

/// Per-occurrence snooze counts (SPEC §5: Snooze max 3 per occurrence).
///
/// The production implementation must persist counts inside the vault
/// (storage thread) with the same protection as medication data: a
/// snooze tap can arrive while the vault is locked, but the *count*
/// must survive relaunch or the cap could be reset by restarting the
/// app. `InMemorySnoozeCounter` exists for tests/previews only and must
/// never be wired as the production counter.
protocol OccurrenceSnoozeCounting: AnyObject {
    func snoozeCount(for occurrenceID: UUID) -> Int
    func recordSnooze(for occurrenceID: UUID)
}

/// Volatile snooze counter for tests and previews. Not for production
/// wiring: counts reset on relaunch, which would weaken the max-3 cap.
final class InMemorySnoozeCounter: OccurrenceSnoozeCounting {
    private var counts: [UUID: Int] = [:]

    func snoozeCount(for occurrenceID: UUID) -> Int {
        counts[occurrenceID, default: 0]
    }

    func recordSnooze(for occurrenceID: UUID) {
        counts[occurrenceID, default: 0] += 1
    }
}

/// Outcome of a snooze action (SPEC §5).
enum SnoozeDecision: Equatable {
    /// A new generic snooze request was scheduled.
    case snoozeScheduled(occurrenceID: UUID, attempt: Int, fireDate: Date)
    /// The occurrence already used all snoozes; nothing was scheduled.
    case exhausted(occurrenceID: UUID)
}

/// Enforces SPEC §5 snooze rules:
///
/// - user-initiated only (invoked solely from the notification action);
/// - **max 3 per occurrence**, counted via an injected counter — the
///   cap is a property of the counter store, so recreating this policy
///   cannot reset it;
/// - the snoozed request is always **generic**: the response path runs
///   while the vault may be locked, so detailed-content preferences
///   (stored in the vault) are unreadable and must never be assumed.
///   This policy therefore has no detail/preferences input at all;
/// - no dose logging: this type can only schedule a notification.
///
/// SPEC gap (reported, not guessed): SPEC §5 fixes the max-3 cap but
/// does **not** state a snooze interval (no duration, no trigger type
/// per attempt). The interval is therefore a required injected
/// parameter with no default; the product/domain decision must supply
/// it before production wiring constructs this policy.
final class SnoozePolicy {
    /// SPEC §5: Snooze (user-initiated only, max 3 per occurrence).
    static let maxSnoozesPerOccurrence = 3

    private let interval: TimeInterval
    private let counter: OccurrenceSnoozeCounting
    private let scheduler: NotificationRequestScheduling
    private let now: () -> Date

    init(
        interval: TimeInterval,
        counter: OccurrenceSnoozeCounting,
        scheduler: NotificationRequestScheduling,
        now: @escaping () -> Date = { Date() }
    ) {
        precondition(interval > 0, "Snooze interval must be positive (SPEC does not fix a value; the caller supplies the product decision).")
        self.interval = interval
        self.counter = counter
        self.scheduler = scheduler
        self.now = now
    }

    /// Handles one Snooze tap for an occurrence.
    ///
    /// - Throws: only if scheduling the request fails. The count is
    ///   recorded *before* scheduling, so a failed add consumes the
    ///   attempt — fail closed toward fewer snoozes, never more.
    func handleSnooze(occurrenceID: UUID) async throws -> SnoozeDecision {
        let used = counter.snoozeCount(for: occurrenceID)
        guard used < Self.maxSnoozesPerOccurrence else {
            return .exhausted(occurrenceID: occurrenceID)
        }

        let attempt = used + 1
        counter.recordSnooze(for: occurrenceID)

        let fireDate = now().addingTimeInterval(interval)
        let content = NotificationContentFactory.makeContent(
            occurrenceID: occurrenceID,
            kind: .doseDue
        )
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        let request = UNNotificationRequest(
            identifier: NotificationRequestID.snooze(occurrenceID: occurrenceID, attempt: attempt),
            content: content,
            trigger: trigger
        )
        try await scheduler.add(request)
        return .snoozeScheduled(occurrenceID: occurrenceID, attempt: attempt, fireDate: fireDate)
    }
}
