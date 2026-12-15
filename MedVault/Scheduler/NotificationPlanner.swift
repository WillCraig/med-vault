// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Whether a schedule is stable enough for a repeating calendar trigger.
///
/// Supplied by the scheduling engine (issues #8/#10, parallel work): this
/// planner is a *projection* over already-materialized occurrences, not
/// the occurrence generator itself. SPEC §5 hybrid rule: "repeating
/// calendar triggers for stable schedules, materialized one-offs for
/// tapering/cyclic/end-dated/paused schedules."
enum ScheduleStability: Equatable {
    case stableRepeating
    case materializedOneOff
}

/// Pure, `Equatable` trigger description (framework triggers are classes
/// without value equality; conversion happens in `NotificationRequestFactory`).
struct CalendarTriggerSpec: Equatable {
    var year: Int?
    var month: Int?
    var day: Int?
    var hour: Int?
    var minute: Int?
    var second: Int?
    var weekday: Int?
    var repeats: Bool
}

/// Trigger forms the planner understands.
enum NotificationTriggerSpec: Equatable {
    case repeatingCalendar(CalendarTriggerSpec)
    case oneOff(fireDate: Date)
}

/// Budget bucket for a planned request (SPEC §5: ≤48 dose + ≤8 reserve).
enum PlannedRequestKind: Equatable {
    case dose
    case refill
    /// An already-scheduled snooze being re-projected by reconcile.
    case snooze
}

extension PlannedRequestKind {
    /// Notification payload kind for content construction.
    var notificationKind: NotificationKind {
        switch self {
        case .dose, .snooze:
            return .doseDue
        case .refill:
            return .refillDue
        }
    }
}

/// One occurrence (or refill threshold) to project into a request.
///
/// `occurrenceID` is the deterministic occurrence identity owned by the
/// scheduling engine (#8); the planner never mints occurrence IDs.
struct NotificationProjectionInput: Equatable {
    var occurrenceID: UUID
    var kind: PlannedRequestKind
    var stability: ScheduleStability
    var trigger: NotificationTriggerSpec
    /// Medication detail for opt-in detailed content. Only ever *carried*
    /// here; `NotificationContentFactory` decides (by preference) whether
    /// it may reach notification content. Default content stays generic.
    var detail: NotificationDetail?
}

/// An active snooze request, re-projected by reconcile so it counts
/// against the reserve budget instead of silently overflowing it.
struct SnoozeProjection: Equatable {
    var occurrenceID: UUID
    var attempt: Int
    var fireDate: Date
}

/// Everything reconcile needs to re-plan the pending set.
struct NotificationPlanInputs: Equatable {
    var doseAndRefill: [NotificationProjectionInput] = []
    var activeSnoozes: [SnoozeProjection] = []
}

/// A concrete request the system center should hold after reconcile.
struct ScheduledNotificationSpec: Equatable {
    var requestID: String
    var occurrenceID: UUID
    var kind: PlannedRequestKind
    var trigger: NotificationTriggerSpec
    var detail: NotificationDetail?
}

/// Budget audit emitted on every plan (SPEC §5: "audited on every reconcile").
struct NotificationBudgetAudit: Equatable {
    var doseCount = 0
    var reserveCount = 0
    var totalCount: Int { doseCount + reserveCount }
    var droppedDoseCount = 0
    var droppedReserveCount = 0
    /// Inputs rejected as inconsistent (stability/trigger mismatch,
    /// past fire dates, duplicate request IDs).
    var skippedInvalidCount = 0

    var isWithinBudget: Bool {
        doseCount <= NotificationBudget.maxDoseRequests
            && reserveCount <= NotificationBudget.maxReserveRequests
            && totalCount <= NotificationBudget.hardMaximum
    }
}

/// The SPEC §5 hard budget: never plan beyond 56 pending requests
/// (system limit 64; target ≤48 dose + ≤8 refill/snooze reserve).
enum NotificationBudget {
    static let hardMaximum = SchedulerInfo.localNotificationRequestBudget // 56
    static let maxDoseRequests = SchedulerInfo.maxDoseRequestBudget // 48
    static let maxReserveRequests = SchedulerInfo.maxReserveRequestBudget // 8
}

/// Result of planning: specs to hold, plus the audit.
struct NotificationPlan: Equatable {
    var specifications: [ScheduledNotificationSpec] = []
    var audit = NotificationBudgetAudit()
}

/// Pure projection from occurrence inputs to a budgeted request plan.
///
/// Rules (all deterministic — input order never affects the result):
/// - Stability/trigger agreement is enforced: stable schedules must use
///   a repeating calendar trigger; materialized schedules (taper /
///   cyclic / end-dated / paused) must use a one-off. Mismatches are
///   skipped and counted, never scheduled half-correctly.
/// - One-offs firing in the past (relative to `now`) are dropped: a
///   reconcile that runs late must not manufacture immediate reminders
///   for past occurrences (or crash on non-positive intervals).
/// - Dose bucket caps at 48; refill + snooze reserve caps at 8; the
///   total can therefore never exceed 56.
/// - Overflow priority (SPEC silent; documented choice): within the
///   dose bucket, earliest time-of-day first, then earliest fire date,
///   then occurrence UUID. Within the reserve bucket, earliest fire
///   date first (snoozes are imminent, refills projected), then UUID.
///   Dropped inputs are counted in the audit, never silently lost.
enum NotificationPlanner {

    static func plan(
        inputs: NotificationPlanInputs,
        now: Date = Date()
    ) -> NotificationPlan {
        var audit = NotificationBudgetAudit()
        var seenRequestIDs = Set<String>()

        let doseSpecs = validatedDoseSpecs(inputs: inputs.doseAndRefill, now: now, audit: &audit, seen: &seenRequestIDs)
        let reserveSpecs = validatedReserveSpecs(inputs: inputs, now: now, audit: &audit, seen: &seenRequestIDs)

        let keptDose = Array(doseSpecs.prefix(NotificationBudget.maxDoseRequests))
        audit.doseCount = keptDose.count
        audit.droppedDoseCount = doseSpecs.count - keptDose.count

        let keptReserve = Array(reserveSpecs.prefix(NotificationBudget.maxReserveRequests))
        audit.reserveCount = keptReserve.count
        audit.droppedReserveCount = reserveSpecs.count - keptReserve.count

        return NotificationPlan(
            specifications: keptDose + keptReserve,
            audit: audit
        )
    }

    // MARK: - Validation + sorting

    private static func validatedDoseSpecs(
        inputs: [NotificationProjectionInput],
        now: Date,
        audit: inout NotificationBudgetAudit,
        seen: inout Set<String>
    ) -> [ScheduledNotificationSpec] {
        var specs: [ScheduledNotificationSpec] = []
        for input in inputs where input.kind == .dose {
            guard isValid(input, now: now) else {
                audit.skippedInvalidCount += 1
                continue
            }
            let requestID = NotificationRequestID.dose(occurrenceID: input.occurrenceID)
            guard seen.insert(requestID).inserted else {
                audit.skippedInvalidCount += 1
                continue
            }
            specs.append(ScheduledNotificationSpec(
                requestID: requestID,
                occurrenceID: input.occurrenceID,
                kind: .dose,
                trigger: input.trigger,
                detail: input.detail
            ))
        }
        return specs.sorted { lhs, rhs in
            doseSortKey(lhs) < doseSortKey(rhs)
        }
    }

    private static func validatedReserveSpecs(
        inputs: NotificationPlanInputs,
        now: Date,
        audit: inout NotificationBudgetAudit,
        seen: inout Set<String>
    ) -> [ScheduledNotificationSpec] {
        var specs: [ScheduledNotificationSpec] = []

        for input in inputs.doseAndRefill where input.kind == .refill {
            // SPEC §5: refill alerts are one-offs (one per threshold crossing).
            guard input.stability == .materializedOneOff,
                  case .oneOff = input.trigger,
                  isValid(input, now: now)
            else {
                audit.skippedInvalidCount += 1
                continue
            }
            let requestID = NotificationRequestID.refill(occurrenceID: input.occurrenceID)
            guard seen.insert(requestID).inserted else {
                audit.skippedInvalidCount += 1
                continue
            }
            specs.append(ScheduledNotificationSpec(
                requestID: requestID,
                occurrenceID: input.occurrenceID,
                kind: .refill,
                trigger: input.trigger,
                detail: input.detail
            ))
        }

        for snooze in inputs.activeSnoozes {
            guard snooze.fireDate > now, snooze.attempt >= 1,
                  snooze.attempt <= SnoozePolicy.maxSnoozesPerOccurrence
            else {
                audit.skippedInvalidCount += 1
                continue
            }
            let requestID = NotificationRequestID.snooze(
                occurrenceID: snooze.occurrenceID,
                attempt: snooze.attempt
            )
            guard seen.insert(requestID).inserted else {
                audit.skippedInvalidCount += 1
                continue
            }
            specs.append(ScheduledNotificationSpec(
                requestID: requestID,
                occurrenceID: snooze.occurrenceID,
                kind: .snooze,
                trigger: .oneOff(fireDate: snooze.fireDate),
                detail: nil // Snoozes are always generic (see SnoozePolicy).
            ))
        }

        return specs.sorted { lhs, rhs in
            reserveSortKey(lhs) < reserveSortKey(rhs)
        }
    }

    private static func isValid(_ input: NotificationProjectionInput, now: Date) -> Bool {
        switch (input.stability, input.trigger) {
        case (.stableRepeating, .repeatingCalendar(let calendar)) where calendar.repeats:
            return true
        case (.materializedOneOff, .oneOff(let fireDate)):
            return fireDate > now
        case (.stableRepeating, .repeatingCalendar),
             (.stableRepeating, .oneOff),
             (.materializedOneOff, .repeatingCalendar),
             (.materializedOneOff, .oneOff):
            return false
        }
    }

    // MARK: - Sort keys (documented overflow priority)

    private static func doseSortKey(_ spec: ScheduledNotificationSpec) -> (Int, Date, String) {
        (timeOfDaySeconds(spec.trigger), spec.trigger.triggerSortDate, spec.occurrenceID.uuidString)
    }

    private static func reserveSortKey(_ spec: ScheduledNotificationSpec) -> (Date, String) {
        (spec.trigger.triggerSortDate, spec.occurrenceID.uuidString)
    }

    private static func timeOfDaySeconds(_ trigger: NotificationTriggerSpec) -> Int {
        switch trigger {
        case .repeatingCalendar(let calendar):
            return (calendar.hour ?? 0) * 3600 + (calendar.minute ?? 0) * 60 + (calendar.second ?? 0)
        case .oneOff(let fireDate):
            let calendar = Calendar.current
            let components = calendar.dateComponents([.hour, .minute, .second], from: fireDate)
            return (components.hour ?? 0) * 3600 + (components.minute ?? 0) * 60 + (components.second ?? 0)
        }
    }
}

extension NotificationTriggerSpec {
    /// Secondary sort date: the fire date, or distant future for repeating
    /// triggers (their primary key is time-of-day).
    var triggerSortDate: Date {
        switch self {
        case .oneOff(let fireDate):
            return fireDate
        case .repeatingCalendar:
            return .distantFuture
        }
    }
}
