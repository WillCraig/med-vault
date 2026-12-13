// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Lock-gate placeholder (Wave 1 scaffold).
///
/// This is the first screen shown on launch. Biometric / passcode
/// gating lands with the Vault module in a later wave; for now the
/// button is an explicit placeholder that only flips local view
/// state and performs no authentication.
struct LockGateView: View {
    var onUnlock: () -> Void = {}

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "lock.fill")
                .font(.largeTitle)
                .accessibilityHidden(true)

            Text("MedVault is locked")
                .font(.title2.weight(.semibold))
                .accessibilityIdentifier("lockGate.title")

            Text("Unlock to view your medication record.")
                .font(.body)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            Button("Unlock (placeholder)", action: onUnlock)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("lockGate.unlockButton")
        }
        .padding()
    }
}
