// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import SwiftUI

/// MedVault application entry point (Wave 1 scaffold).
///
/// SwiftUI app lifecycle only. The app is fully on-device: it has no
/// accounts, no backend, and no third-party SDKs.
@main
struct MedVaultApp: App {
    var body: some Scene {
        WindowGroup {
            RootView()
        }
    }
}
