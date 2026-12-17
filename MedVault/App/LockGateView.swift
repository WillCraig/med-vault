// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// Lock gate: the first (and, while locked, only) interactive screen.
///
/// Unlock runs through `VaultLockController`: passcode gate, then
/// `deviceOwnerAuthentication` (Face ID / Touch ID or device passcode,
/// SPEC §2), then the vault session. Failures stay on this screen with a
/// recoverable message and a retry button; there is no bypass.
///
/// The passcode-not-set failure shows the SPEC §2 consequence plainly:
/// the vault is protected by the device passcode, so removing the
/// passcode permanently deletes the vault key and its data.
struct LockGateView: View {
    @ObservedObject var controller: VaultLockController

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

            if showsCreateVault, controller.lockFailure == nil {
                // First run: disclose the passcode consequence before
                // the vault is created (SPEC §2–§3).
                Text(passcodeDisclosureText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("lockGate.creationDisclosure")
            }

            failureMessage

            if controller.state == .authenticating {
                ProgressView()
                    .accessibilityIdentifier("lockGate.progress")
            }

            Button(unlockButtonTitle) {
                if showsCreateVault {
                    Task { await controller.createVault() }
                } else {
                    Task { await controller.unlock() }
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(controller.state == .authenticating)
            .accessibilityIdentifier("lockGate.unlockButton")
        }
        .padding()
        .onAppear {
            // Prompt promptly on (re-)lock; the system Face ID/passcode
            // prompt is the unlock gate (SPEC §2). A later failure stays
            // on this screen for an explicit retry. On first run (no
            // vault provisioned) there is nothing to unlock: wait for
            // the explicit Create Vault tap, after the disclosure.
            if controller.state == .locked, controller.isProvisioned {
                Task { await controller.unlock() }
            }
        }
    }

    /// First run: no vault exists yet, so the primary action creates
    /// it (passcode-gated in the controller + session) instead of
    /// attempting an unlock that cannot succeed.
    private var showsCreateVault: Bool {
        !controller.isProvisioned && !controller.isUnlocked
    }

    private var unlockButtonTitle: String {
        if showsCreateVault {
            return controller.state == .authenticating ? "Creating…" : "Create Vault"
        }
        switch controller.state {
        case .authenticating:
            return "Unlocking…"
        case .failed:
            return "Try Again"
        case .locked, .unlocked:
            return "Unlock"
        }
    }

    @ViewBuilder
    private var failureMessage: some View {
        if let failure = controller.lockFailure {
            VStack(spacing: 8) {
                Text(failureMessageText(failure))
                    .font(.body)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .accessibilityIdentifier("lockGate.errorMessage")

                if failure == .passcodeNotSet || failure == .passcodeStatusUnknown {
                    Text(passcodeDisclosureText)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("lockGate.passcodeDisclosure")
                }
            }
        }
    }

    private func failureMessageText(_ failure: VaultLockFailure) -> String {
        switch failure {
        case .passcodeNotSet:
            return "Set a device passcode to use MedVault."
        case .passcodeStatusUnknown:
            return "MedVault could not verify your device passcode. Your data stays locked."
        case .authenticationFailed:
            return "Unlocking didn’t work. Try again."
        case .biometryLockout:
            return "Face or finger unlock is locked. Use your device passcode to unlock."
        case .authenticationUnavailable:
            return "Unlocking isn’t available right now. Your data stays locked."
        case .vaultUnavailable:
            return "MedVault couldn’t open your vault. Your data stays locked — nothing was changed."
        }
    }

    /// SPEC §2 disclosure: Removing the passcode deletes
    /// `WhenPasscodeSetThisDeviceOnly` items (the vault key). Shown before
    /// any medication is entered, whenever the passcode gate refuses.
    private var passcodeDisclosureText: String {
        "Your vault is protected by your device passcode. If you remove your "
            + "device passcode, the vault key is permanently deleted and your "
            + "MedVault data is lost. An encrypted export is the only way to "
            + "move your data to another device."
    }
}
