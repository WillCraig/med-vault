// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Domain module placeholder (Wave 1 scaffold).
///
/// Per SPEC this module will define the pure domain model —
/// records, courses, revisions, and events — plus occurrence
/// expansion (turning schedules into concrete dose occurrences)
/// and adherence calculation. It has no persistence or UI
/// dependencies by design.
enum DomainInfo {
    /// Core record types the domain model is built from.
    static let recordKinds = ["record", "course", "revision", "event"]

    /// Whether the domain layer derives dose occurrences from schedules.
    static let derivesOccurrences = true

    /// Whether the domain layer computes adherence.
    static let computesAdherence = true
}
