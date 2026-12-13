// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Root shell.
///
/// Per SPEC the locked state is shown first: the app always starts
/// behind the lock gate, and only an explicit unlock reveals the
/// Today screen.
struct RootView: View {
    @State private var isUnlocked = false

    var body: some View {
        if isUnlocked {
            TodayView()
        } else {
            LockGateView {
                isUnlocked = true
            }
        }
    }
}
