// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Today placeholder (Wave 1 scaffold).
///
/// Future home of today's doses and adherence. Intentionally empty
/// of medication data until the Domain and Store modules land.
struct TodayView: View {
    var body: some View {
        NavigationStack {
            ContentUnavailableView(
                "Nothing scheduled today",
                systemImage: "pills",
                description: Text("Your medications and doses will appear here.")
            )
            .navigationTitle("Today")
        }
    }
}
