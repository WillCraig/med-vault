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
/// Notification reconcile (SPEC §5 / issue #6) runs opportunistically
/// while unlocked — on unlock, foreground, and timezone change — and
/// never while locked (a locked vault cannot be read). Edit/log
/// triggers land with the domain flows that produce them (#15/#16).
/// The production inputs provider is empty until the scheduling
/// engine/domain (#8/#10) can materialize occurrences from the vault;
/// reconcile then registers categories and cancels stale requests.
///
/// Layering: unlocked content at the back, the privacy cover above it
/// whenever the snapshot must be obscured, and the lock gate on top
/// while locked (the lock gate itself contains no medication data).
struct RootView: View {
    @StateObject private var lockController: VaultLockController
    @State private var reconciler: NotificationReconciler?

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
        _reconciler = State(wrappedValue: MainActor.assumeIsolated {
            NotificationReconciler(
                center: UserNotificationCenterRequestScheduler(),
                inputsProvider: { NotificationPlanInputs() },
                canReconcile: { controller.isUnlocked }
            )
        })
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
            reconcile(.appBecameActive)
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.protectedDataWillBecomeUnavailableNotification)) { _ in
            lockController.handleProtectedDataWillBecomeUnavailable()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.significantTimeChangeNotification)) { _ in
            reconcile(.timeZoneChanged)
        }
        .onChange(of: lockController.state) { _, newState in
            if newState == .unlocked {
                reconcile(.vaultUnlocked)
            }
        }
    }

    private func reconcile(_ trigger: ReconcileTrigger) {
        guard let reconciler, lockController.isUnlocked else { return }
        Task {
            _ = try? await reconciler.reconcile(trigger: trigger)
        }
    }
}
