# MedVault App Store compliance pack (issue #20)

Status: **in-repo portion only.** The repo now holds the privacy policy text and
the App Store checklist and store copy. App Store Connect declarations, age
rating, privacy policy hosting, and the in-app policy link are **not done** and
remain pending manual steps listed below.

This document is the working checklist for the App Store submission. It follows
`SPEC.md` §8 and §10, `SECURITY.md`, and
[`docs/plain-language-glossary.md`](plain-language-glossary.md). Re-check all
answers against the shipping build before submitting; do not submit this file's
recommendations as if they were already entered in App Store Connect.

## 1. In-repo status (verified by static inspection)

| Item | Repo path | Status in this slice |
| --- | --- | --- |
| Privacy policy text | [`docs/privacy-policy.md`](privacy-policy.md) | Added. Word-consistent with **Data Not Collected** (on-device only, no accounts/servers/iCloud, no network code, no third-party SDKs/analytics/ads/crash reporting, local reminders only, user-initiated encrypted export only, no HealthKit in v1, no interaction checking / not medical advice). |
| Privacy manifest | `MedVault/PrivacyInfo.xcprivacy` | Already present on `main` (added in Wave 1 scaffold). Declares `NSPrivacyTracking = false`, empty `NSPrivacyTrackingDomains`, empty `NSPrivacyCollectedDataTypes`, empty `NSPrivacyAccessedAPITypes`. Already listed in the `MedVault` target Resources build phase. No edit needed in this PR. |
| Encryption declaration key | `MedVault/Info.plist` | Already present on `main`: `ITSAppUsesNonExemptEncryption = false`. Already used via `INFOPLIST_FILE = MedVault/Info.plist` in both Debug and Release app configurations. No edit needed in this PR. |
| Dependencies | `MedVault.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` | No SPM dependencies. Apple frameworks only. |
| HealthKit | `MedVault/Info.plist`, Swift sources | No HealthKit entitlement, framework import, or purpose strings. |

### Why `PrivacyInfo.xcprivacy` and the encryption key were not edited

Both files already exist and already contain the required declarations.
`MedVault/PrivacyInfo.xcprivacy` is in the `MedVault` target's Resources build
phase (`PrivacyInfo.xcprivacy in Resources` in `project.pbxproj`), and
`MedVault/Info.plist` already sets `ITSAppUsesNonExemptEncryption` to `false`.
Touching either file would add no compliance value and would add unnecessary
project risk. CI must still confirm the manifest ends up in the built `.app`
bundle and the built Info.plist contains the encryption key (see §7).

### Notes for future changes

- If future code uses a required-reason API (for example `UserDefaults` or file
  timestamp APIs), update `NSPrivacyAccessedAPITypes` in
  `MedVault/PrivacyInfo.xcprivacy` with the matching reason code in the same PR.
- If a future version adds HealthKit, analytics, iCloud, remote push, or any
  network code, stop and update the SPEC threat model, this checklist, the
  privacy policy, the manifest, and the App Store privacy answers together.
  These are design-break changes under `SECURITY.md`, not routine copy edits.

## 2. App Store Connect privacy answers (PENDING manual entry)

Recommended answers for the App Privacy questionnaire, matching
`docs/privacy-policy.md` and `PrivacyInfo.xcprivacy`:

- **Do you or your third-party partners collect data from this app?** No.
  Result: **Data Not Collected**.
- **Data types:** none selected (no contact info, health/fitness, location,
  identifiers, usage data, diagnostics, purchases, or any other type).
- **Tracking:** No. No tracking domains, no ATT prompt, no cross-app tracking.
- **Third-party partners:** none.
- **Data linked to the user / used to track:** not applicable because no data
  is collected.

Reminder: keeping "Data Not Collected" true depends on the shipped binary
having no third-party SDKs, no network code, no analytics, and no crash
reporting. The no-network lint gate and dependency audit enforce this.

## 3. Privacy policy URL and in-app link (PENDING manual / follow-up code)

- **Hosted URL (manual, PENDING):** publish `docs/privacy-policy.md` at a public
  HTTPS URL (for example a GitHub Pages/static page for this repo), then enter
  that URL in App Store Connect. No URL is hosted by this PR.
- **In-app link (PENDING, not in this slice):** the AC calls for an in-app
  privacy policy link. This slice makes no Swift behavior changes, so the link
  is not wired into the app yet. A later UI PR should show the same
  `docs/privacy-policy.md` text/link and must stay word-consistent with the
  hosted URL and the App Store answers.
- Policy text and App Store answers must tell the identical story. If one
  changes, update the other and this checklist in the same PR.

## 4. Age rating (PENDING manual entry)

Recommended App Store Connect age rating questionnaire answer per SPEC §10:

- **Medical/Treatment Information:** **Frequent / Yes** →
  **17+ / 16+** (Apple's current age-rating tiers may label this 16+ or 17+;
  confirm the tier shown by App Store Connect when the questionnaire is
  completed).
- No other content categories are expected to apply (no violence, sexual
  content, gambling, profanity, drugs/tobacco/alcohol content beyond the
  medication-record purpose, user-generated content, or unrestricted web
  access).

This is a recommended answer only. The questionnaire has **not** been
submitted in App Store Connect.

## 5. Encryption / export compliance notes (PENDING Connect confirmation)

Repo state:

- `MedVault/Info.plist` sets `ITSAppUsesNonExemptEncryption` to `false`.
- The app uses only Apple operating-system cryptography: CryptoKit
  (AES-256-GCM), Security / Secure Enclave key wrapping, and CommonCrypto
  (PBKDF2-HMAC-SHA256) from the OS. No third-party crypto libraries.
- Because encryption is limited to Apple OS cryptography and the app uses no
  non-exempt encryption, `ITSAppUsesNonExemptEncryption = false` is the
  intended declaration and no CCATS, self-classification report, or French
  encryption declaration is expected.

Pending manual steps:

- Confirm the export-compliance answers in App Store Connect (and verify the
  key is present in the submitted build's Info.plist).
- If any non-Apple crypto dependency or non-exempt encryption is ever added,
  stop and reassess export compliance before submission.

## 6. Store listing copy (proposed v1 copy, pending manual entry)

Uses record / remind / log language only. No diagnosis, treatment suggestion,
"take it now" advice, interaction-checking claim, streak/shame language, or
compliance/security overclaim. No unverified future features.

### App name

MedVault (working title; final store name pending availability check)

### Subtitle (30 characters max)

Medication record and reminders

### Promotional text (170 characters max)

Keep a private, encrypted record of your medications and doses on this device.
No accounts, no servers, no tracking. Local reminders help you log doses.

### Description

MedVault is a free, open-source medication record and reminder app for iPhone
and iPad. It helps you keep a private, encrypted record of your medications,
schedules, and dose history on this device.

**Record and log**
Add a medication, dose, and schedule in under a minute. Tap once to log a
scheduled dose as taken, skipped, or partial. Log an as needed dose when you
take it. Undo a log within 8 seconds if you tap by mistake. Dose history stays
on your device.

**Remind**
Local reminders are scheduled on your device only. By default, reminders show
generic text such as "MedVault reminder" and "A scheduled dose is due. Tap to
view." You can turn on an option to show medication names and doses on the lock
screen, where anyone holding your phone can see them. MedVault recommends
leaving that option off. Supply and refill estimates use the counts you enter.

**Private by design**
No accounts, no servers, no iCloud sync, and no network code. No third-party
SDKs, analytics, ads, or crash reporting. Your record is encrypted when stored
on this device, and the app lock uses your device passcode or face or finger
unlock. Data leaves only when you export and share it yourself as a
passphrase-encrypted file. There is no recovery service: if you lose your
export passphrase, the export cannot be recovered. Removing your device
passcode permanently deletes your vault key and your MedVault data.

**Not medical advice**
MedVault records, reminds, and logs only. It does not diagnose, treat, or
recommend any medication or dose. MedVault does not check interactions. Ask
your prescriber or pharmacist. If you think you may have taken the wrong dose,
contact your clinician, pharmacist, or poison control promptly.

MedVault does not use HealthKit in v1.

### Keywords (100 characters max)

medication,reminder,dose,log,private,encrypted,on-device,supply,refill,schedule

### Suggested review notes

MedVault has no accounts and no server. All data is local to the device.
No network code, no third-party SDKs, no analytics, and no HealthKit. The app
does not check drug interactions and does not give medical advice; this is
stated in the app and in the listing. The app uses only Apple OS frameworks for
encryption (CryptoKit, Security/Secure Enclave, CommonCrypto PBKDF2) and sets
`ITSAppUsesNonExemptEncryption` to `false`.

### Copy check against the glossary

- [x] Uses record / remind / log language; no "track", "adherence",
  "compliance", "missed", "failed", "streak", "warning", or praise/shame copy.
- [x] No interaction-checking claim or medical advice.
- [x] Includes: "MedVault does not check interactions. Ask your prescriber or
  pharmacist."
- [x] No account/sync/cloud/recovery promise; states no recovery service and
  that removing the device passcode deletes the vault key and data.
- [x] No compliance/legal/certification claim and no "unhackable" or
  "100% secure" overclaim; states the passcode/unlock limit.
- [x] No unverified feature promise (no HealthKit in v1; no mention of future
  interaction checking).
- [ ] Final review against the built app before submission (manual, PENDING).

## 7. Pending manual / App Store Connect checklist

Do not mark these done until they are actually completed outside this PR:

- [ ] Host `docs/privacy-policy.md` at a public HTTPS URL (PENDING manual).
- [ ] Enter the privacy policy URL in App Store Connect (PENDING manual).
- [ ] Add the in-app privacy policy link/text in a Swift/UI follow-up PR
  (PENDING; out of scope for this no-Swift slice).
- [ ] Complete App Privacy questionnaire as **Data Not Collected**, tracking
  **No** (PENDING manual, App Store Connect).
- [ ] Complete Age Rating questionnaire with Medical/Treatment Information —
  Frequent → 16+/17+ tier confirmed by Connect (PENDING manual).
- [ ] Confirm Export Compliance answers in App Store Connect with
  `ITSAppUsesNonExemptEncryption = false` (PENDING manual).
- [ ] Enter final store listing copy and review notes (PENDING manual).
- [ ] Verify on Mac/CI that the built `MedVault.app` bundle contains
  `PrivacyInfo.xcprivacy` and that the built Info.plist contains
  `ITSAppUsesNonExemptEncryption = false` (PENDING Mac/CI verification; static
  project inspection says both are wired).
- [ ] Confirm the shipping build still has no third-party dependencies, no
  HealthKit entitlement/usage strings, and passes the no-network lint gate.
- [ ] Re-read the policy, Connect answers, and store listing together before
  submission to confirm they tell the same story.

## 8. Known risks / open items

- On Linux we can verify `project.pbxproj` textually (the manifest file
  reference is in the `MedVault` group and its build file is in the app target
  Resources phase), but we cannot run `xcodebuild` here. The built-bundle check
  in §7 needs Mac or GitHub-hosted macOS CI.
- The in-app privacy policy link is not implemented in this slice because this
  slice is docs-only (no Swift behavior changes).
- This pack does not replace App Review or legal review; it records the
  intended v1 answers and keeps repo copy aligned with SPEC.
