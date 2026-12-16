// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Opaque cover shown over the unlocked content whenever the snapshot
/// must be obscured (SPEC §2: "obscure the app-switcher snapshot
/// synchronously on resign-active").
///
/// The cover contains no medication data — only the app name and a lock
/// glyph — so the system app-switcher snapshot and the lock screen can
/// never capture plaintext PHI from it. It is fully opaque (no
/// transparency effects) regardless of Reduce Transparency settings.
struct PrivacyCoverView: View {
    var body: some View {
        ZStack {
            Color(.systemBackground)

            VStack(spacing: 12) {
                Image(systemName: "lock.fill")
                    .font(.largeTitle)
                    .accessibilityHidden(true)

                Text("MedVault")
                    .font(.title3.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("MedVault")
        .accessibilityIdentifier("privacyCover")
    }
}
