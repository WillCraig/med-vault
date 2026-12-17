# MedVault — SPEC v1 (Wave 0 consolidated, 2026-12-13)

Working title: MedVault. Free, open source (Apache-2.0), iPhone + iPad, native Swift/SwiftUI, iOS 26+. Public repo: WillCraig/med-vault.
Consolidated decisively from Wave 0 reports 1–10 (`hidden_files/wave0/report-1.md` … `report-10.md`). Conflicts are resolved below with rationale — nothing is parked for Will. MedVault is Muse-driven until Will says he has installed it; merges to main require green tests + green security regression suite, never broken/unverified work.

## 1. Threat model (first, by design)

**Product thesis:** Medication data exists in plaintext only in the memory of the unlocked app. Everywhere else — disk, backups, notifications, exports — it is ciphertext, generic, or absent.

**Assets:** medication identities/doses/instructions, schedules, dose-event history, prescriber/pharmacy notes, supply counts, the data-encryption key (DEK).

**In scope (we claim protection against):** opportunistic theft of a locked device; locked-device (BFU) forensic extraction; casual snooping by someone holding an unlocked-for-other-purposes phone briefly; backup extraction (iCloud/computer backups must yield no plaintext and no migratable key).

**Out of scope (we must never imply protection against):** a jailbroken/compromised device; an after-first-unlock (AFU) device whose passcode is known or coerced; someone who can compel the user's face/finger; a household member who knows the device passcode (see §2 — the passcode is the root of trust). Store copy, onboarding, and FAQ must state this scoping honestly.

**Trust boundaries:** app sandbox vs. system notification daemon (outside encryption — treat all notification metadata as observable); app vs. share-sheet destinations (only user-initiated encrypted export crosses); app vs. backups (excluded + ThisDeviceOnly keys); no network boundary exists because there is no network code.

**Fail closed everywhere:** auth error, AES-GCM tag failure, missing/invalidated Enclave key, or corrupt store → recoverable error state. Never silently re-key, never overwrite a good vault with an empty one, never fall back to plaintext or a software key on physical hardware.

**No jailbreak-detection theatre.** Only reliable facts are checked: passcode set? biometrics enrolled/available? Secure Enclave present?

**Residual risk (accepted, documented):** plaintext in memory while unlocked; notification metadata in the system daemon; export security rests entirely on the user's passphrase; no seamless device migration (encrypted export is the only migration path — onboarding must say so).

## 2. Identity, lock, and key hierarchy — DECIDED

- **Root of trust is the iOS device passcode. No separate app PIN in v1.** (R1/R2 agree.) An app PIN would be a weak, reusable, offline-brute-forceable secret; the device passcode is Secure-Enclave-throttled and is what Data Protection is built on. Vault creation is refused on a passcode-less device, with the fail-closed consequence disclosed (removing the passcode deletes `WhenPasscodeSetThisDeviceOnly` items).
- **Unlock gate:** `LocalAuthentication` `deviceOwnerAuthentication` (biometrics or passcode).
- **Key hierarchy:** Secure Enclave P-256 key (Security framework, tagged, permanent, non-exportable) wraps a random 256-bit DEK; CryptoKit AES-256-GCM encrypts data. No third-party crypto, no SQLCipher.
- **Enclave ACL:** `[.privateKeyUsage, .biometryCurrentSet, .or, .devicePasscode]`, `kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly`. `.biometryCurrentSet` invalidates the key if a new biometric is enrolled — decided over `.userPresence`/`.biometryAny`, which survive hostile re-enrollment. If no biometrics are enrolled at creation, create with devicePasscode-only and rotate after enrollment while unlocked.
- **ECIES variant:** default `eciesEncryptionStandardX963SHA256AESGCM` (R1); R2 proposed the cofactor variant. Decided: the real-hardware spike (Issue: Enclave spike) verifies the standard variant first and falls back to cofactor only if the spike fails — the spike result, not preference, settles it. Simulators prove nothing here.
- **Lock behaviour:** lock immediately on entering background; obscure the app-switcher snapshot synchronously on resign-active (brief `.inactive` tolerance only for calls/Face ID prompts). Plaintext caches and the DEK reference are dropped on lock. Everything autosaves encrypted per mutation, so locking loses nothing.
- **Post-quantum:** ML-KEM Enclave wrapping is deferred to v1.1 behind the wrapping abstraction (R2). Classical P-256 ECIES is v1.
- **Enclave spike status (implementation, 2026-12-15):** `SecureEnclaveDEKWrapper` implements the decisions above — permanent tagged Enclave P-256 key, ACL `[.privateKeyUsage, .biometryCurrentSet, .or, .devicePasscode]` / `WhenPasscodeSetThisDeviceOnly` (devicePasscode-only when no biometrics are enrolled), ECIES `eciesEncryptionStandardX963SHA256AESGCM` wrap/unwrap of a random 256-bit DEK, and fail-closed errors with no software-key fallback. **The physical-hardware portion of the spike is not yet executed** (no physical device was available to the implementing agent; simulators prove nothing here). Still required to close the spike: on a physical Face ID iPhone and iPad on iOS 26 — (1) create/wrap/unwrap succeeds with the standard variant, else record the cofactor result; (2) enrolling a new biometric invalidates the key; (3) passcode fallback works after biometry lockout; (4) device builds fail closed with no software-key fallback. Record the model/iOS versions and outcome here when run.

## 3. Encrypted store — DECIDED (resolving R1 vs R2 vs R3)

- **Decision: SwiftData as a transactional container holding ciphertext only (R2), rejecting both alternatives.** R1's whole-vault blob is rejected: whole-file rewrite per mutation is corruption- and scale-fragile and loses transactional safety. R3's field-level encryption with plaintext medication names/structure is rejected: names are PHI and must not sit in plaintext SQLite/WAL files.
- Every record (medication, course, schedule revision, dose event, notes) is individually sealed with **AES-256-GCM, fresh random 96-bit nonce per encryption**, AAD binding domain + format version + record kind + record UUID + schema version + key ID (anti-transplant/anti-downgrade). The store file, its sidecars, `UserDefaults`, logs, and Spotlight must never contain plaintext PHI.
- Store directory: `NSFileProtectionComplete`, excluded from backup, `cloudKitDatabase: .none` explicitly. Data Protection is defence-in-depth, not the encryption claim.
- Plaintext lives only in transient in-memory domain objects in an unlocked session.
- No recovery service, escrow, account, or vendor reset. Loss of Enclave key / passcode removal / device replacement without an encrypted export = permanent data loss, disclosed before the first medication is entered, with encrypted export easily reachable.

## 4. Data model + scheduling engine — DECIDED

- **Four layers (R3):** `MedicationRecord` (reusable drug identity) → `MedicationCourse` (one prescription episode; lifecycle active/held/ended/archived) → immutable versioned `ScheduleRevision` (timing + dose; changes add a revision, never mutate history) → append-only `DoseEvent` log (taken/skipped/partial, actual time, quantity; corrections append a superseding event; status on-time/late/missed is a pure derived function, never stored truth).
- Schedules are versioned `Codable` rule blobs (not nine entity tables). Dates are local calendar dates, never bare absolute `Date`s for schedule intent.
- **Occurrences are materialized deterministically** for ~14 days forward (history retained ~400 days; dose events never pruned), with deterministic UUIDs from course+revision+slot so regeneration is idempotent.
- **Timezone:** per-schedule behaviour, default `.followCurrentTimeZone` (wall-clock); `.fixedTimeZone` and `.elapsedInterval` (e.g. q8h) available. Past occurrences are immutable; only future ones regenerate on timezone change.
- **DST:** nonexistent times shift forward and are flagged; ambiguous times fire once (first instant) — double-dosing risk beats wall-clock purity.
- **Adherence definitions (named, never a bare %):** Headline = **Taken Rate** = (taken + partial) ÷ due, due excluding future/held/pre-start/post-end occurrences, attributed by scheduled date, weighted by occurrences. Secondary: On-Time Rate, Coverage (PDC-style). **PRN is excluded from the headline.** UI is counts-first ("24 of 27 scheduled doses logged in the last 7 days" — R6).

## 5. Local notifications — DECIDED (resolving R4 vs R6)

- **Generic content by default, always:** "MedVault reminder" / "A scheduled dose is due. Tap to view." Medication name/dose on the lock screen is a default-off opt-in behind a warning. `userInfo` carries only an occurrence UUID + kind — never names/doses.
- **No dose logging from notifications in v1 (stricter R6/R1 position wins over R4's foreground-action proposal):** notification actions are **Snooze** (user-initiated only, max 3 per occurrence) and **Open MedVault** only. Taken/Skip writes happen only inside the unlocked app. No unauthenticated background write path exists.
- **Hybrid scheduling under a hard budget:** repeating calendar triggers for stable schedules, materialized one-offs for tapering/cyclic/end-dated/paused schedules. **Never plan beyond 56 pending requests** (system limit 64; target ≤48 dose + ≤8 refill/snooze reserve), audited on every reconcile. Reconcile opportunistically whenever the vault is unlocked; never depend on background execution (a locked vault cannot be read in the background, by design).
- `.timeSensitive` interruption level; **no critical-alerts entitlement in v1.** Permission is requested once, after a primer, when the first medication is saved — never at first launch, never provisionally. Denied permission = persistent in-app diagnostics banner, not an error state.
- Refill alerts: one one-off per medication at the projected threshold-crossing date, recomputed on every log/edit. Supply is user-owned arithmetic, decremented on Taken, forecast by running the schedule engine forward; defaults warn 7 days / urgent 3 days.

## 6. UX / adherence — DECIDED

Today is a list of **occurrences**, not medications. One tap logs Taken/Skipped (no confirmation, no reason picker); 8-second undo (true reversal: restores notification + supply) plus later edit. Late logging is a neutral secondary path; the app never gives missed/late-dose medical guidance — only the user's own notes field speaks. **No streaks, no shameware, no red missed badges**; Skipped is a neutral, legitimate outcome. Add-a-medication completes in <60s with 3 required fields (name, dose, schedule); everything else is progressive disclosure. Onboarding: ≤3 skippable screens, no account/email/iCloud prompt, no notification ask. Multiple on-device profiles are allowed (patient + dependents on one device); there is no caregiver sync (see §10).

## 7. Encrypted export / import — DECIDED (resolving R1/R2 vs R8)

- **Format v1 (R8 wins on specifics):** `.mvault` file, binary envelope + JSON header + AES-256-GCM ciphertext (CryptoKit, 12-byte nonce, 16-byte tag, entire header as AAD), filename `medvault-backup-YYYY-MM-DD.mvault` (no med/device names). Export never reuses the on-device DEK.
- **KDF: PBKDF2-HMAC-SHA256 via CommonCrypto `CCKeyDerivationPBKDF`, 1,000,000 iterations, 32-byte random salt** (R8's 1M supersedes R2's 600k floor), HKDF-SHA256 domain-separated subkeys, 16-byte HMAC key-check verifier. CryptoKit has no PBKDF2/Argon2 on iOS 26 and zero-dependency rules out third-party KDFs in v1; the envelope is KDF-agile for a future v2. **Argon2id is explicitly deferred, not promised.**
- **Passphrase:** NFC-normalized UTF-8, no trim/case-fold, floor 15 characters, no composition rules; recommended path is a generated 6-word Diceware-style passphrase (~77 bits) with a write-it-down step. **Lost passphrase = lost export, permanently** — no recovery key, hint, or escrow, stated before the passphrase is typed.
- **Import:** limits (file size, iteration ceiling, counts) enforced *before* key derivation (anti-DoS); preview-then-commit with diff counts; Merge (default; dose events append-only union by UUID, records last-write-wins by `updatedAt`, absence never means deletion, deletions are explicit tombstones, settings never imported in Merge) / Replace-all (extra friction + pre-import snapshot) / Cancel. One transaction, full rollback on failure, re-import is idempotent.
- Doctor PDF/plain-text summary is a separate, deliberately frictional feature: per-export interstitial listing contents, NOT-ENCRYPTED warning, fresh device-owner re-auth, no "don't ask again."
- No QR bulk transfer in v1 (arithmetic: real vaults are 5–50 KB, a QR holds ~1–3 KB). Format is public and spec-first: `docs/export-format.md`, golden vectors, and an independent reference decryptor in-repo from first release.

## 8. Explicit v1 rejections

- **Drug-interaction database — REJECTED for v1.** Reasoning: (1) a credible interaction database is huge, clinically maintained data that cannot ship credibly in a zero-network, zero-SDK app and can never update; (2) a stale, partial, or wrong checker is more dangerous than none — it manufactures false reassurance in a safety-critical domain; (3) sourcing one creates exactly the network/licensing temptation the security model forbids; (4) MedVault is a recorder/reminder, never a recommender (FDA enforcement-discretion posture for medication reminders depends on making no treatment/interaction claims). Mitigation is honest UX: the disclaimer "MedVault does not check interactions. Ask your prescriber/pharmacist." in onboarding, README, and store copy — stated proudly, not buried. Same reasoning rejects an RxNorm/drug database and drug-name search in v1; autocomplete uses only the user's own past entries.
- **HealthKit — NOT in v1: no read, no write, no entitlement, no purpose strings (R9 wins over R5's in-v1 optional import).** Writing would move data out from behind the app lock into a shared, iCloud-synced store; the iOS 26 Medications API is read-only anyway, so it cannot round-trip MedVault's logs and would create a divergent second source of truth. A one-time, off-by-default, read-only import is a **v1.1 candidate only**, gated on a fresh threat review.
- Also rejected/deferred for v1: widgets, Live Activities, Watch app, Siri/Shortcuts/App Intents logging, share/app extensions, URL schemes carrying data, caregiver/cloud sync, accounts, iCloud/CloudKit, analytics/crash reporting/MetricKit, critical alerts, QR transfer, ML-KEM (v1.1), Argon2id (format v2 candidate). Each returning surface needs its own threat review.

## 9. Accessibility — DECIDED

WCAG 2.2 AA floor, Apple HIG where stricter. Semantic text styles only (no fixed point sizes); layouts must survive AX5 on the narrowest iPhone and iPad 1/3 Split View with vertical reflow, no clipping/horizontal scrolling for dose content. VoiceOver is a designed navigation model: one swipe = one medication/occurrence spoken as a complete sentence, custom rotors and row actions, no unlabeled controls (merge-blocking). No information by color/sound/vibration/motion alone — state always pairs icon + text; charts ship text summaries. 44×44pt targets with separation. Reduce Motion / Reduce Transparency respected unconditionally (Liquid Glass falls back to opaque). Plain language grade ~6–8, units spelled out ("milligrams", never "mcg"; "as needed", never "PRN" in UI). Destructive/dose-changing actions get a read-back confirmation naming the exact item. Full Keyboard Access, Switch Control, and Voice Control are v1 scope; focus is managed and announced on every mutation.

## 10. Privacy, App Store, and positioning — DECIDED

- **"Data Not Collected" label, mechanically true:** zero third-party SDKs in the shipped binary, zero SPM dependencies, Apple frameworks only. Privacy policy URL is mandatory despite collecting nothing, and policy / in-app link / label answers must tell the identical story.
- **Encryption export compliance:** Apple-OS cryptography only → `ITSAppUsesNonExemptEncryption = false`, exempt, no CCATS/French declaration. Linking any third-party crypto flips this — a compliance constraint on §2/§7 choices.
- **Age rating:** declare Medical/Treatment Information — Frequent, accept 16+.
- **Positioning (R5):** complement to Apple Health, never a clone or "replacement" in v1; wedge = supply/refill countdown, tapering, PRN max-dose guardrails, forgiving dose windows, biometric lock, passphrase-encrypted full-history export. Free forever: no ads, no subscription, history/export never paywalled.
- Copy rule everywhere: record/remind/log language only; no diagnosis, treatment suggestion, or "take it now" advice.

## 11. Testing, CI, and verification gates — DECIDED (R10, with Will's CI rule superseding)

- Swift Testing for unit/integration; XCTest/XCUITest only for UI flows, accessibility audits, and performance baselines. Zero third-party test dependencies; hand-written protocol fakes for clock, biometrics, Keychain, notifications, filesystem. Synthetic fixture data only — never plausible real regimens.
- **SecurityRegression suite is non-skippable and build-breaking** (tagged `.security`, separate test plan, empty-plan guard: CI fails if 0 security tests execute). Security logic modules require 100% line+branch coverage of logic (reviewed glue exclusions only); export/import is fuzzed (round-trip, wrong passphrase, bit-flip, truncation, downgrade, malformed header; single indistinguishable `decryptionFailed` error).
- **No-network gate, three layers, fails closed:** (a) source lint denying `URLSession`/`NWConnection`/Network/CFNetwork/WebKit/analytics imports, (b) dependency/entitlement audit, (c) built-binary symbol/strings audit.
- **CI — DECIDED against R10's self-hosted-only recommendation:** Will's 2026-12-13 rule supersedes — the repo is public, so **GitHub-hosted macOS runners are free and are the primary CI** (build + unit tests + security regression + lint on every PR and push to main). This also removes R10's self-hosted fork-PR RCE risk. Local Mac runs remain under the disk governor.
- Simulator biometrics are advisory only; a scripted real-device lock checklist (Face ID, Touch ID if available) gates releases. Performance baselines: cold launch-to-locked, unlock, stats over 10k events, 1-year schedule expansion; >20% regression fails.
- Merge rule: merge to main only with local/CI tests green **and** security regression suite green. No holds for Will's review; never merge broken or unverified work.

## 12. Architecture / scaffold shape (for Wave 1)

SwiftUI app, iPhone+iPad, modules: `App` (shell, lock gate), `Vault` (Enclave key management, DEK lifecycle), `Store` (SwiftData ciphertext container + record sealing), `Domain` (records/courses/revisions/events, occurrence generation, adherence), `Scheduler` (notification projection/reconcile), `Export` (.mvault format, KDF, import merge), `SecurityRegression` tests, `ci` (GitHub Actions + no-network audit scripts). No `Package.resolved` entries in v1.
