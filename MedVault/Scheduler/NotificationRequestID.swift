// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Deterministic pending-request identifiers for local notifications.
///
/// Determinism is what makes reconcile idempotent (issue #6): re-planning
/// the same occurrence yields the same identifier, so schedule changes
/// *replace* requests instead of duplicating them. Identifiers contain
/// only an occurrence UUID (and snooze attempt number) — never medication
/// names or doses, which must not reach the system notification store.
enum NotificationRequestID {
    static func dose(occurrenceID: UUID) -> String {
        "dose-\(occurrenceID.uuidString)"
    }

    static func refill(occurrenceID: UUID) -> String {
        "refill-\(occurrenceID.uuidString)"
    }

    static func snooze(occurrenceID: UUID, attempt: Int) -> String {
        "snooze-\(occurrenceID.uuidString)-\(attempt)"
    }
}
