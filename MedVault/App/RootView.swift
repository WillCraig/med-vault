// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI
import UIKit

/// Root shell.
///
/// Per SPEC §2 the app always starts behind the lock gate. Lifecycle
/// notifications drive the lock controller synchronously:
/// - `willResignActive` obscures the app-switcher snapshot immediately
///   (privacy cover, no state change — brief `.inactive` tolerance);
/// - `didEnterBackground` locks immediately and drops the vault session;
/// - protected-data-unavailable also locks (fail closed).
///
/// Layering: unlocked content at the back, the privacy cover above it
/// whenever the snapshot must be obscured, and the lock gate on top
/// while locked (the lock gate itself contains no medication data).
struct RootView: View {
    @StateObject private var lockController: VaultLockController

    init(lockController: VaultLockController? = nil) {
        // SwiftUI creates views on the main actor; the default controller
        // is the production wiring (real `LocalAuthentication` + the
        // fail-closed unprovisioned vault session until issues #1–#3 land).
        let controller = lockController ?? MainActor.assumeIsolated {
            VaultLockController(
                authenticator: LocalAuthenticationDeviceAuthenticator(),
                unlocker: UnprovisionedVaultUnlocker()
            )
        }
        _lockController = StateObject(wrappedValue: controller)
    }

    var body: some View {
        ZStack {
            if lockController.isUnlocked {
                TodayView()
            }

            if lockController.isSnapshotObscured {
                PrivacyCoverView()
                    .ignoresSafeArea()
            }

            if !lockController.isUnlocked {
                LockGateView(controller: lockController)
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            lockController.handleWillResignActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            lockController.handleDidEnterBackground()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            lockController.handleDidBecomeActive()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            lockController.handleProtectedDataWillBecomeUnavailable()
        }
    }
}
