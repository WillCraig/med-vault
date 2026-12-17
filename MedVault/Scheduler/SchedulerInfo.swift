// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Scheduler module placeholder (Wave 1 scaffold).
///
/// Per SPEC the Scheduler is a notification projection: it turns
/// upcoming dose occurrences into local notification requests.
/// iOS caps pending local notification requests per app, so the
/// projection must stay within a hard budget of 56 requests and
/// re-project as time advances. Local notifications only — nothing
/// is ever scheduled through a remote push service.
enum SchedulerInfo {
    /// Hard cap on pending local notification requests (SPEC budget).
    static let localNotificationRequestBudget = 56

    /// Dose-notification sub-budget within the hard cap (SPEC §5:
    /// target ≤48 dose + ≤8 refill/snooze reserve; system limit is 64,
    /// MedVault never plans beyond 56).
    static let maxDoseRequestBudget = 48

    /// Reserve sub-budget for refill + snooze requests (SPEC §5).
    static let maxReserveRequestBudget = 8

    /// Whether reminders are scheduled locally on this device only.
    static let usesLocalNotificationsOnly = true
}
