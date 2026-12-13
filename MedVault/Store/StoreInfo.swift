// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Store module placeholder (Wave 1 scaffold).
///
/// Per SPEC the SwiftData store is ciphertext-only: rows hold
/// encrypted payloads produced by the Vault, never plaintext
/// medication records. The persistent container lands in a later
/// wave; this type records the invariant for tests and reviewers.
enum StoreInfo {
    /// Whether the store persists ciphertext rather than plaintext.
    static let isCiphertextOnly = true

    /// Whether the store is local to this device (no sync of any kind).
    static let isOnDeviceOnly = true
}
