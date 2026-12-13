# MedVault — GitHub Issues (Wave 0, deduplicated + risk-scored)

Risk: Low / Medium / High. `security-critical` is a label, not a hold — issues merge when tests + security regression suite are green (Will, 2026-12-13). Source reports: `hidden_files/wave0/report-1.md` … `report-10.md`. Spec: `files/SPEC.md`.

## Counts
- High: 9 · Medium: 13 · Low: 4 · Total: 26

---

### 1. [High] [security-critical] Secure Enclave key + DEK wrap spike on real iOS 26 hardware
AC: On a physical Face ID iPhone and iPad on iOS 26: create Enclave P-256 key with ACL `[.privateKeyUsage, .biometryCurrentSet, .or, .devicePasscode]` / `WhenPasscodeSetThisDeviceOnly`; ECIES wrap/unwrap of a random 256-bit DEK succeeds with `eciesEncryptionStandardX963SHA256AESGCM` (or record cofactor fallback result); enrolling a new biometric invalidates the key; passcode fallback works after biometry lockout; device builds fail closed with no software-key fallback. Result documented in SPEC §2.

### 2. [High] [security-critical] Vault key management + lock lifecycle
AC: Vault creation refused without a device passcode (with data-loss disclosure); unlock via `deviceOwnerAuthentication`; lock immediately on background, snapshot obscured synchronously on resign-active; DEK/plaintext caches dropped on lock; auth/GCM/key failures show a recoverable error and never re-key or overwrite the vault.

### 3. [High] [security-critical] Ciphertext-only SwiftData store
AC: All records sealed AES-256-GCM (fresh 96-bit nonce, AAD = domain+version+kind+UUID+schema+keyID); store + WAL/journal/temp files, UserDefaults, logs, and Spotlight contain no plaintext PHI (verified by binary/file audit tests); store dir is `NSFileProtectionComplete`, backup-excluded, `cloudKitDatabase: .none`; corrupt store fails closed and preserves the original file.

### 4. [High] [security-critical] No-network enforcement gate (3 layers)
AC: CI fails on: (a) source containing `URLSession`, `NWConnection`, Network/CFNetwork/WebKit or analytics imports; (b) any SPM dependency, network/iCloud/APNs entitlement; (c) networking symbols/strings in the built binary. Gate is in the GitHub Actions workflow and fails closed.

### 5. [High] [security-critical] Encrypted export format v1 (.mvault) + KDF
AC: PBKDF2-HMAC-SHA256 (CommonCrypto) 1,000,000 iterations, 32-byte salt, HKDF domain-separated subkeys; AES-256-GCM with full header as AAD + HMAC key-check verifier; golden test vectors pass; wrong passphrase / bit-flip / truncation / downgrade all yield the single `decryptionFailed` error; import limits enforced before KDF; `docs/export-format.md` + independent reference decryptor in repo.

### 6. [High] Notification scheduler: hybrid triggers under the 56-request budget
AC: Repeating triggers for stable schedules, materialized one-offs for taper/cyclic/end-dated/paused; pending count never exceeds 56 (target ≤48 dose + ≤8 reserve) and is audited on every reconcile; reconcile runs on unlock/foreground/edit/log/timezone change; deleting a medication cancels its requests; schedule changes replace, never duplicate.

### 7. [High] Real-device lock checklist + release security checklist
AC: Scripted checklist executed on Face ID hardware (Touch ID if available) covering biometryCurrentSet invalidation, passcode fallback, lockout, snapshot obscuring, and backup-exclusion; release PR template requires checklist sign-off + binary audit + Privacy Manifest / "Data Not Collected" consistency check.

### 8. [High] Scheduling engine: occurrences, DST, and timezone rules
AC: Deterministic idempotent occurrence generation (14 days forward); DST nonexistent times shift forward + flagged, ambiguous times fire once; three timezone behaviours (follow/fixed/elapsed) honoured; past occurrences immutable on timezone change; taper/cyclic/end-dated schedules generate correctly against hand-computed fixtures.

### 9. [High] SecurityRegression suite + empty-plan guard
AC: Dedicated tagged `.security` suite in its own test plan; CI fails if the plan executes 0 tests; security tests cannot be disabled/excluded without a PR changing this policy; security modules at 100% line+branch logic coverage (reviewed glue exclusions only).

### 10. [Medium] Data model: records, courses, revisions, append-only dose events
AC: Four-layer model per SPEC §4; dose changes create new ScheduleRevisions without mutating history; corrections append superseding DoseEvents; on-time/late/missed derived purely from (occurrence, events, windows); PRN events exist but are excluded from Taken Rate.

### 11. [Medium] Adherence statistics with named definitions
AC: Taken Rate (headline), On-Time Rate, and Coverage computed weighted-by-occurrence over a 10k-event fixture matching hand-computed expectations; UI always names the definition and shows counts first; PRN excluded from headline.

### 12. [Medium] Generic-by-default notifications + privacy opt-in
AC: Default title/body contain no medication name/dose; `userInfo` contains only occurrence UUID + kind; detailed notifications are a default-off opt-in behind a warning; actions are Snooze (max 3/occurrence) and Open only — no dose logging from notifications; no badge/CarPlay/provisional authorization.

### 13. [Medium] Notification permission flow + denied-state diagnostics
AC: Permission requested once, after a primer, on first medication save (never at launch); denied state shows a persistent banner + Settings deep link and a sub-setting diagnostics checklist (alert/sound/lock-screen/time-sensitive) re-checked on every foreground; copy honestly states Focus mode is undetectable.

### 14. [Medium] Refill / supply tracking + threshold alerts
AC: Supply decremented on Taken (incl. PRN), incremented on refill; days-remaining forecast runs the schedule engine forward (correct for taper/cyclic); exactly one threshold notification per crossing (defaults 7d warn / 3d urgent, configurable); refill resets the alert.

### 15. [Medium] Today occurrence list + one-tap logging + undo
AC: Today lists occurrences, not medications; Taken/Skipped commit in one tap with no interstitial; 8-second undo fully reverses (event, supply, notification) with VoiceOver announcement + haptic; late logging via one sheet with neutral classification; no streaks/shame copy (banned-word list enforced in copy review).

### 16. [Medium] Add-medication flow (<60s, 3 required fields) + onboarding
AC: Name + dose + schedule (sensible defaults) complete the flow; all other fields are progressive disclosure; onboarding ≤3 skippable screens, no account/email/iCloud/notification prompts; passcode requirement, no-migration, and no-interaction-checking disclosures shown plainly.

### 17. [Medium] Import merge engine (preview-then-commit)
AC: Diff preview (created/updated/conflicts/deletions, date range) before any write; Merge = dose-event union by UUID + record last-write-wins by `updatedAt` + tombstone-only deletions + settings never imported; Replace-all requires extra friction + pre-import snapshot; whole import is one transaction with rollback; re-import is a no-op.

### 18. [Medium] Doctor summary export (plaintext, deliberately frictional)
AC: Separate menu item/icon from encrypted backup; per-export interstitial lists exact contents + NOT-ENCRYPTED warning + fresh device-owner re-auth; no "don't ask again"; temp file deleted after share-sheet completes/cancels.

### 19. [Medium] Accessibility implementation + automated audits
AC: All screens pass `performAccessibilityAudit`; AX5 layouts reflow with no clipping/overlap on narrowest iPhone + iPad 1/3 Split View; medication rows are single VoiceOver elements spoken as complete sentences with custom actions/rotors; 44pt targets; Reduce Motion/Transparency honoured; Full Keyboard Access, Switch Control, Voice Control reach every action.

### 20. [Medium] App Store compliance pack
AC: Privacy policy (in-app + URL) word-consistent with "Data Not Collected" answers; `PrivacyInfo.xcprivacy` declares no collected data; `ITSAppUsesNonExemptEncryption = false` (Apple crypto only); age rating declared Medical/Treatment — Frequent (16+); store copy uses record/remind/log language only, with the no-interaction-checking disclaimer.

### 21. [Medium] GitHub Actions CI on hosted macOS runners
AC: `.github/workflows/ci.yml` runs on GitHub-hosted macOS: build + unit tests + SecurityRegression + no-network gate + lint/format on every PR and push to main; Xcode version pinned; full pipeline <10 min; no secrets required; fork PRs run safely on hosted runners.

### 22. [Medium] UI flow suite (XCUITest) for core journeys
AC: Named flows (unlock, add med, log dose, undo, snooze, refill, export, import preview, denied-permission banner) pass on iPhone + iPad iOS 26 simulators; locked-launch test asserts no fixture data in the accessibility tree; elements located by `accessibilityIdentifier`; zero `sleep()` in the target.

### 23. [Low] Plain-language string glossary + copy rules
AC: In-repo glossary: units spelled out, no Latin abbreviations in UI ("as needed", not "PRN"), grade 6–8 reading level, counts-first stats phrasing, banned shame/streak vocabulary list; applied to all v1 strings.

### 24. [Low] Performance baselines
AC: XCTMetric baselines recorded for cold launch-to-locked, unlock, stats over 10k events, 1-year schedule expansion; >20% regression fails the release plan.

### 25. [Low] Test hygiene: parallel safety + quarantine policy
AC: Suite passes parallelized on 2 simulator clones, 3 consecutive runs, zero flakes; no wall-clock/sleep assertions; any disabled test carries a linked issue + owner + expiry ≤1 release; synthetic-data-only fixture rule documented in CONTRIBUTING.

### 26. [Low] Multiple on-device profiles
AC: Patient + dependent profiles managed entirely on one device with separate vault views; no account, sharing, or sync implied anywhere in UI/copy; profile switch requires unlock.
