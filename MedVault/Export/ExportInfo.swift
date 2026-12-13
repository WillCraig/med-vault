// Copyright 2026 The MedVault contributors
// SPDX-License-Identifier: Apache-2.0

import Foundation

/// Export module placeholder (Wave 1 scaffold).
///
/// Per SPEC an export is a single `.mvault` file, encrypted with a
/// user passphrase via PBKDF2-HMAC-SHA256 at 1,000,000 iterations.
/// The file leaves the device only when the user shares it
/// themselves. The format and implementation land in a later wave.
enum ExportInfo {
    /// File extension of an encrypted export.
    static let fileExtension = "mvault"

    /// Key-derivation function name.
    static let kdf = "PBKDF2-HMAC-SHA256"

    /// PBKDF2 iteration count required by SPEC.
    static let pbkdf2Iterations = 1_000_000
}
