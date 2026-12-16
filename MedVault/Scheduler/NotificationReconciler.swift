// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import UserNotifications

/// Events that trigger a reconcile (issue #6: "reconcile runs on
/// unlock/foreground/edit/log/timezone change").
enum ReconcileTrigger: Equatable {
    case vaultUnlocked
    case appBecameActive
    case scheduleEdited
    case doseLogged
    case timeZoneChanged
}

/// Audit record returned (and reported via `onAudit`) by *every* reconcile.
struct ReconcileAudit: Equatable {
    var trigger: ReconcileTrigger
    /// Whether the vault was unlocked and the reconcile actually ran.
    /// A locked vault cannot be read in the background, by design
    /// (SPEC §5) — a locked reconcile is a no-op that never asks the
    /// inputs provider for data.
    var didRun: Bool
    var pendingBefore: Int
    var scheduledCount: Int
    var cancelledCount: Int
    var plan: NotificationPlan
}

/// System-center boundary for reconcile (extends the add-only scheduler).
protocol NotificationCenterAccess: NotificationRequestScheduling {
    /// Identifiers of currently pending requests.
    func pendingRequestIdentifiers() async -> [String]
    /// Cancels pending requests with these identifiers.
    func removePendingRequests(withIdentifiers identifiers: [String]) async
    /// Registers the notification categories (idempotent).
    func registerCategories(_ categories: Set<UNNotificationCategory>)
}

extension UserNotificationCenterRequestScheduler: NotificationCenterAccess {
    func pendingRequestIdentifiers() async -> [String] {
        await withCheckedContinuation { continuation in
            center.getPendingNotificationRequests { requests in
                continuation.resume(returning: requests.map(\.identifier))
            }
        }
    }

    func removePendingRequests(withIdentifiers identifiers: [String]) async {
        guard !identifiers.isEmpty else { return }
        center.removePendingNotificationRequests(withIdentifiers: identifiers)
    }

    func registerCategories(_ categories: Set<UNNotificationCategory>) {
        center.setNotificationCategories(categories)
    }
}

/// Converts a planned spec into a framework request.
///
/// Content always goes through `NotificationContentFactory`, so the
/// generic-by-default rules (and the detailed opt-in gate) apply to
/// reconciled requests exactly as to snoozes. Snooze specs carry no
/// detail and are built with default (generic) preferences regardless.
enum NotificationRequestFactory {

    static func makeRequest(
        spec: ScheduledNotificationSpec,
        preferences: NotificationPrivacyPreferences,
        now: Date
    ) -> UNNotificationRequest {
        let content: UNMutableNotificationContent
        switch spec.kind {
        case .snooze:
            content = NotificationContentFactory.makeContent(
                occurrenceID: spec.occurrenceID,
                kind: .doseDue
            )
        case .dose, .refill:
            content = NotificationContentFactory.makeContent(
                occurrenceID: spec.occurrenceID,
                kind: spec.kind.notificationKind,
                detail: spec.detail,
                preferences: preferences
            )
        }

        let trigger: UNNotificationTrigger
        switch spec.trigger {
        case .repeatingCalendar(let calendarSpec):
            var components = DateComponents()
            components.year = calendarSpec.year
            components.month = calendarSpec.month
            components.day = calendarSpec.day
            components.hour = calendarSpec.hour
            components.minute = calendarSpec.minute
            components.second = calendarSpec.second
            components.weekday = calendarSpec.weekday
            trigger = UNCalendarNotificationTrigger(
                dateMatching: components,
                repeats: calendarSpec.repeats
            )
        case .oneOff(let fireDate):
            // The planner drops past one-offs; clamp defensively so a
            // borderline race can never produce a non-positive interval.
            let interval = max(1, fireDate.timeIntervalSince(now))
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
        }

        return UNNotificationRequest(
            identifier: spec.requestID,
            content: content,
            trigger: trigger
        )
    }
}

/// Projects planned inputs onto the system center under the 56 budget.
///
/// Reconcile semantics (issue #6):
/// - categories are (re)registered on every run;
/// - pending requests not in the plan are cancelled (this covers
///   medication deletion and schedule edits — the inputs provider
///   simply no longer emits them);
/// - a planned request whose spec changed since the last reconcile is
///   cancelled and re-added (replace, never duplicate — identifiers
///   are deterministic, and the system center also replaces on
///   duplicate adds);
/// - unchanged requests are left alone (reconcile is idempotent);
/// - the pending count can never exceed 56: the plan is budget-capped
///   before anything is added, and stale requests are cancelled first;
/// - every run emits a `ReconcileAudit` (callback + return value).
///
/// Input supply is injected: the scheduling engine/domain (issues
/// #8/#10) materializes occurrences and refill projections from the
/// unlocked vault. Until that lands the production provider returns
/// no inputs (nothing exists to project), and reconcile still
/// registers categories and cancels anything stale.
@MainActor
final class NotificationReconciler {
    private let center: NotificationCenterAccess
    private let inputsProvider: () async -> NotificationPlanInputs
    private let preferences: NotificationPrivacyPreferences
    private let canReconcile: @MainActor () -> Bool
    private let now: () -> Date
    private let onAudit: (ReconcileAudit) -> Void

    /// Specs applied by the last completed reconcile, keyed by request
    /// ID. In-memory only: after a relaunch every desired spec counts
    /// as changed, causing a cancel + re-add of the desired set — wasteful
    /// by one cycle, never incorrect, never duplicative.
    private var lastAppliedSpecs: [String: ScheduledNotificationSpec] = [:]

    init(
        center: NotificationCenterAccess,
        inputsProvider: @escaping () async -> NotificationPlanInputs,
        preferences: NotificationPrivacyPreferences = NotificationPrivacyPreferences(),
        canReconcile: @escaping @MainActor () -> Bool = { true },
        now: @escaping () -> Date = { Date() },
        onAudit: @escaping (ReconcileAudit) -> Void = { _ in }
    ) {
        self.center = center
        self.inputsProvider = inputsProvider
        self.preferences = preferences
        self.canReconcile = canReconcile
        self.now = now
        self.onAudit = onAudit
    }

    @discardableResult
    func reconcile(trigger: ReconcileTrigger) async throws -> ReconcileAudit {
        guard canReconcile() else {
            // Locked vault: never read inputs (SPEC §5 — a locked vault
            // cannot be read in the background, by design). Still emit
            // the audit so callers can observe the skipped run.
            let audit = ReconcileAudit(
                trigger: trigger,
                didRun: false,
                pendingBefore: 0,
                scheduledCount: 0,
                cancelledCount: 0,
                plan: NotificationPlan()
            )
            onAudit(audit)
            return audit
        }

        center.registerCategories(NotificationCategories.allCategories)

        let currentNow = now()
        let inputs = await inputsProvider()
        let plan = NotificationPlanner.plan(inputs: inputs, now: currentNow)
        precondition(plan.audit.isWithinBudget, "Planner produced an over-budget plan")

        let pendingBefore = await center.pendingRequestIdentifiers()
        let desiredByID = Dictionary(
            plan.specifications.map { ($0.requestID, $0) },
            uniquingKeysWith: { first, _ in first }
        )

        var identifiersToCancel = Set<String>()
        var specsToSchedule: [ScheduledNotificationSpec] = []

        for (requestID, spec) in desiredByID {
            if lastAppliedSpecs[requestID] == spec {
                continue // Unchanged: leave the pending request alone.
            }
            specsToSchedule.append(spec)
            if pendingBefore.contains(requestID) {
                identifiersToCancel.insert(requestID) // Replace, never duplicate.
            }
        }
        for identifier in pendingBefore where desiredByID[identifier] == nil {
            identifiersToCancel.insert(identifier) // Deleted / stale requests.
        }

        // Cancel first so the pending count never exceeds the budget
        // at any instant during the transition.
        if !identifiersToCancel.isEmpty {
            await center.removePendingRequests(withIdentifiers: Array(identifiersToCancel).sorted())
        }
        for spec in specsToSchedule.sorted(by: { $0.requestID < $1.requestID }) {
            let request = NotificationRequestFactory.makeRequest(
                spec: spec,
                preferences: preferences,
                now: currentNow
            )
            try await center.add(request)
        }
        lastAppliedSpecs = desiredByID

        let audit = ReconcileAudit(
            trigger: trigger,
            didRun: true,
            pendingBefore: pendingBefore.count,
            scheduledCount: specsToSchedule.count,
            cancelledCount: identifiersToCancel.count,
            plan: plan
        )
        onAudit(audit)
        return audit
    }
}
