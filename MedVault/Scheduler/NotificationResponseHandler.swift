// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation
import UserNotifications

/// Outcome of handling a local-notification response (SPEC §5).
///
/// There is intentionally no dose-logging outcome: Taken/Skip writes
/// happen only inside the unlocked app. This handler's only effectful
/// path is delegating a Snooze tap to `SnoozePolicy`.
enum NotificationResponseOutcome: Equatable {
    /// Open MedVault (the presented UI will show the lock gate first).
    case openApp(occurrenceID: UUID?)
    /// A Snooze tap was processed.
    case snooze(SnoozeDecision)
    /// Unknown/malformed response; nothing happened.
    case ignored
}

/// Pure payload extracted from a notification response.
///
/// `UNNotificationResponse` has no public initializer, so the mapping
/// from the framework type lives in one place (`init(response:)`) and
/// the decision logic operates on this struct, which tests can build
/// directly.
struct NotificationResponsePayload {
    var actionIdentifier: String
    var occurrenceID: UUID?
    var kind: NotificationKind?

    init(actionIdentifier: String, occurrenceID: UUID?, kind: NotificationKind?) {
        self.actionIdentifier = actionIdentifier
        self.occurrenceID = occurrenceID
        self.kind = kind
    }

    init(response: UNNotificationResponse) {
        actionIdentifier = response.actionIdentifier
        let userInfo = response.notification.request.content.userInfo
        if let rawID = userInfo[NotificationUserInfoKey.occurrenceID] as? String {
            occurrenceID = UUID(uuidString: rawID)
        } else {
            occurrenceID = nil
        }
        if let rawKind = userInfo[NotificationUserInfoKey.kind] as? String {
            kind = NotificationKind(rawValue: rawKind)
        } else {
            kind = nil
        }
    }
}

/// Routes notification responses to Snooze-or-Open and nothing else.
///
/// - Snooze (`medvault.snooze`) on a dose-due payload → `SnoozePolicy`.
/// - Open (`medvault.open`), the system default tap
///   (`UNNotificationDefaultActionIdentifier`), and even a missing
///   action identifier on a known payload → open the app (lock gate
///   is presented by the shell; this handler never assumes unlocked).
/// - Anything else — including any hypothetical Taken/Skip/dismiss
///   identifier — is ignored. The handler holds no dose-writing
///   dependency, so logging from here is structurally impossible.
final class NotificationResponseHandler {
    private let snoozePolicy: SnoozePolicy

    init(snoozePolicy: SnoozePolicy) {
        self.snoozePolicy = snoozePolicy
    }

    func handle(_ payload: NotificationResponsePayload) async -> NotificationResponseOutcome {
        switch payload.actionIdentifier {
        case NotificationActionID.snooze:
            guard payload.kind == .doseDue, let occurrenceID = payload.occurrenceID else {
                return .ignored
            }
            do {
                return .snooze(try await snoozePolicy.handleSnooze(occurrenceID: occurrenceID))
            } catch {
                // Scheduling failed; the attempt was already consumed
                // by the policy (fail closed). Nothing else to do —
                // the delegate must still complete its handler.
                return .ignored
            }
        case NotificationActionID.open, UNNotificationDefaultActionIdentifier:
            return .openApp(occurrenceID: payload.occurrenceID)
        default:
            return .ignored
        }
    }

    /// Framework-facing entry point for a future
    /// `UNUserNotificationCenterDelegate` (wiring deferred with the
    /// snooze-interval decision and the vault-backed counter; see
    /// `SnoozePolicy`).
    func handle(response: UNNotificationResponse) async -> NotificationResponseOutcome {
        await handle(NotificationResponsePayload(response: response))
    }
}
