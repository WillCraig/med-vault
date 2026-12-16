// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import UserNotifications

/// Kinds of local notification MedVault schedules (SPEC §5).
///
/// Stored in `userInfo` as the raw value; the notification daemon is
/// outside the encryption boundary, so this is the *only* payload
/// metadata a notification may carry besides the occurrence UUID.
enum NotificationKind: String, Equatable {
    case doseDue = "doseDue"
    case refillDue = "refillDue"
}

/// `userInfo` keys for scheduled notifications.
///
/// SPEC §5: "`userInfo` carries only an occurrence UUID + kind — never
/// names/doses." Exactly these two keys are ever set; tests pin the set.
enum NotificationUserInfoKey {
    static let occurrenceID = "occurrenceID"
    static let kind = "kind"
}

/// Notification category identifiers (SPEC silent on the literal strings;
/// these constants are the documented scheme).
enum NotificationCategoryID {
    static let doseReminder = "medvault.doseReminder"
    static let refill = "medvault.refill"
}

/// Notification action identifiers.
///
/// SPEC §5 is exclusive: actions are **Snooze** and **Open MedVault**
/// only. There is deliberately no Taken/Skipped/log action identifier
/// anywhere in the codebase — dose writes happen only inside the
/// unlocked app, so no unauthenticated background write path exists.
enum NotificationActionID {
    static let snooze = "medvault.snooze"
    static let open = "medvault.open"
}

/// Privacy preferences for notification content (SPEC §5).
///
/// `detailedNotificationsEnabled` is the default-off opt-in that puts a
/// medication name/dose on the lock screen. The warning copy below must
/// be shown before the user can turn it on (settings UI lands with the
/// notification-permission work, issue #13); until then no production
/// wiring enables it. Persistence of this preference lives inside the
/// vault (storage thread), so a locked app cannot read it — which is
/// why snoozed notifications are always generic (see `SnoozePolicy`).
struct NotificationPrivacyPreferences: Equatable {
    var detailedNotificationsEnabled = false
}

/// Caller-supplied detail for the opt-in detailed content.
///
/// Formatting the name/dose text is the domain layer's job (issues
/// #8/#10); this type only carries already-formatted strings across the
/// factory boundary. It must never be placed in `userInfo`, request
/// identifiers, or logs.
struct NotificationDetail: Equatable {
    var medicationName: String
    var doseText: String
}

/// Copy constants for notification privacy (SPEC §5).
enum NotificationPrivacyCopy {
    /// Exact generic dose-reminder strings from SPEC §5.
    static let genericDoseTitle = "MedVault reminder"
    static let genericDoseBody = "A scheduled dose is due. Tap to view."

    /// Generic refill strings. SPEC §5 gives no verbatim refill copy;
    /// this neutral wording is the minimal generic form (no medication
    /// identity) and should be revisited when refill alerts land (#14).
    static let genericRefillTitle = "MedVault reminder"
    static let genericRefillBody = "A refill is due. Tap to view."

    /// Warning that must precede enabling detailed notifications
    /// (SPEC §5: "default-off opt-in behind a warning"). SPEC requires
    /// the warning; it does not dictate verbatim text.
    static let detailedOptInWarning =
        "Medication names and doses will appear on your lock screen, "
        + "where anyone holding your phone can see them. "
        + "MedVault recommends keeping detailed notifications off."
}

/// Builds local-notification content under SPEC §5's privacy rules:
///
/// - Generic by default, always: no medication name/dose, even if a
///   `NotificationDetail` is supplied while the opt-in is off (or the
///   vault is locked and preferences are unreadable).
/// - Detailed content only when `detailedNotificationsEnabled` **and**
///   a detail was supplied. Title is the medication name, body is the
///   caller-formatted dose text — no copy is invented here.
/// - `.timeSensitive` interruption level; no badge (issue #12); no
///   critical-alerts entitlement usage (SPEC §5).
/// - `userInfo` contains exactly occurrence UUID + kind.
enum NotificationContentFactory {

    static func makeContent(
        occurrenceID: UUID,
        kind: NotificationKind,
        detail: NotificationDetail? = nil,
        preferences: NotificationPrivacyPreferences = NotificationPrivacyPreferences()
    ) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()

        let useDetail = preferences.detailedNotificationsEnabled && detail != nil
        switch kind {
        case .doseDue:
            if useDetail, let detail {
                content.title = detail.medicationName
                content.body = detail.doseText
            } else {
                content.title = NotificationPrivacyCopy.genericDoseTitle
                content.body = NotificationPrivacyCopy.genericDoseBody
            }
            content.categoryIdentifier = NotificationCategoryID.doseReminder
        case .refillDue:
            if useDetail, let detail {
                content.title = detail.medicationName
                content.body = detail.doseText
            } else {
                content.title = NotificationPrivacyCopy.genericRefillTitle
                content.body = NotificationPrivacyCopy.genericRefillBody
            }
            content.categoryIdentifier = NotificationCategoryID.refill
        }

        content.interruptionLevel = .timeSensitive
        // SPEC is silent on sound; leave the system default (nil) rather
        // than choosing a sound here.
        content.sound = nil
        // Issue #12: no badge. Never set a badge number.
        content.badge = nil

        content.userInfo = makeUserInfo(occurrenceID: occurrenceID, kind: kind)
        return content
    }

    /// The complete `userInfo` payload: occurrence UUID + kind, nothing else.
    static func makeUserInfo(occurrenceID: UUID, kind: NotificationKind) -> [AnyHashable: Any] {
        [
            NotificationUserInfoKey.occurrenceID: occurrenceID.uuidString,
            NotificationUserInfoKey.kind: kind.rawValue,
        ]
    }
}

/// Notification categories registered with the system (SPEC §5).
///
/// Dose reminders expose exactly Snooze + Open. Refill alerts expose
/// Open only (a refill has no dose occurrence to snooze; snooze-count
/// semantics are per-occurrence). Snooze carries no authentication
/// requirement: SPEC does not require unlock to snooze, and requiring
/// it would defeat snoozing from the lock screen. Open uses
/// `.foreground` so it always launches into the unlocked-app flow
/// (which then presents the lock gate).
enum NotificationCategories {
    static func doseReminderCategory() -> UNNotificationCategory {
        let snooze = UNNotificationAction(
            identifier: NotificationActionID.snooze,
            title: "Snooze",
            options: []
        )
        let open = UNNotificationAction(
            identifier: NotificationActionID.open,
            title: "Open MedVault",
            options: [.foreground]
        )
        return UNNotificationCategory(
            identifier: NotificationCategoryID.doseReminder,
            actions: [snooze, open],
            intentIdentifiers: [],
            options: []
        )
    }

    static func refillCategory() -> UNNotificationCategory {
        let open = UNNotificationAction(
            identifier: NotificationActionID.open,
            title: "Open MedVault",
            options: [.foreground]
        )
        return UNNotificationCategory(
            identifier: NotificationCategoryID.refill,
            actions: [open],
            intentIdentifiers: [],
            options: []
        )
    }

    static var allCategories: Set<UNNotificationCategory> {
        [doseReminderCategory(), refillCategory()]
    }
}

/// Minimal scheduling boundary used by `SnoozePolicy` (and later the
/// reconcile planner, issue #6). Production uses the
/// `UNUserNotificationCenter` adapter; tests inject recording fakes.
protocol NotificationRequestScheduling: AnyObject {
    func add(_ request: UNNotificationRequest) async throws
}

/// Production `NotificationRequestScheduling` over the system center.
/// Also conforms to `NotificationCenterAccess` (see NotificationReconciler.swift).
final class UserNotificationCenterRequestScheduler: NotificationRequestScheduling {
    let center: UNUserNotificationCenter

    init(center: UNUserNotificationCenter = .current()) {
        self.center = center
    }

    func add(_ request: UNNotificationRequest) async throws {
        try await center.add(request)
    }
}
