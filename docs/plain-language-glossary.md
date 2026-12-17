# MedVault plain-language copy glossary and rules

Status: **v1, normative for all user-facing strings** (issue #23; SPEC §4, §6, §9, §10).

This file is the single place to check before you write or review any MedVault copy:
app screens, buttons, errors, notifications, onboarding, export/import, settings,
accessibility labels, the Face ID purpose string, and store listing text.

Plain language is part of the product. MedVault is a recorder and reminder, not a
doctor, not a lawyer, and not a security guarantee. The words we show must match
that honestly.

---

## 1. Voice and reading level

- **Target grade 6–8 reading level.** Use short sentences (aim for 15 words or
  fewer), common words, and one idea per sentence.
- **Talk to one person: "you."** Refer to MedVault as "MedVault" or "we" only
  when needed.
- **Use active voice.** Say who does what: "MedVault keeps your record on this
  device," not "Your record is kept on this device."
- **Define a term the first time it appears on a screen.** Prefer a plain phrase
  over a technical word whenever one exists.
- **Do not use jargon, idioms, or metaphors** in UI strings. "Vault," "dose," and
  "schedule" are fine because they are in this glossary.
- **One term for one thing.** Use the "Use" wording in these tables everywhere.
  Do not swap in synonyms for variety.
- **Sentence case** for buttons, labels, and headings: "Create vault," "Try
  again," "Nothing scheduled today." Capitalize only proper names (MedVault,
  Face ID, Touch ID, Today as a screen title, Apple product names).
- **No blame, no praise traps.** See §7 for banned words and neutral replacements.

Internal code identifiers may use `prn`, `missed`, `DEK`, `occurrence`, and similar
terms. They must never reach a user-facing string; map them to the glossary wording
below.

---

## 2. Security and privacy terms

Keep security copy factual and scoped to what SPEC §1–§3 actually claim. Do not
promise protection against threats that are out of scope.

| Use this | What it means (plain version) | Avoid in UI |
| --- | --- | --- |
| **vault** | Your private, encrypted record of medications, schedules, and dose history on this device. | database, account, storage, profile data |
| **your device passcode** | The passcode that unlocks your iPhone or iPad. It is the root of trust for your vault. | PIN, app passcode, password (reserve "passphrase" for exports) |
| **Face ID** / **Touch ID** | Apple's face or fingerprint unlock, named only when referring to that specific feature. | biometrics, biometric authentication, FaceID |
| **face or finger unlock** | The generic name when the copy covers both Face ID and Touch ID. | biometric unlock, face/finger scan |
| **app lock** / **locked** / **unlock** | MedVault starts locked and needs your device passcode or face or finger unlock to open. | login, sign in, log in, session |
| **on this device** / **on-device** | The record is stored on your iPhone or iPad. Nothing is sent to a server. There is no account, no server, and no iCloud sync. | cloud, synced, online, "your data never leaves your device" (see note below) |
| **encrypted** | Scrambled with a key so other people cannot read it. Explain once in context if needed: "encrypted (locked with a key only your device can use)." | unhackable, military-grade, bank-level, 100% secure, encoded, scrambled |
| **vault key** | The key that unlocks your encrypted vault. It is protected by your device's built-in security hardware and your device passcode. | DEK, data encryption key, wrapped key, private key |
| **built-in security hardware** | Plain replacement for Secure Enclave or Keychain in most UI copy. Use "Secure Enclave" only if the specific Apple feature must be named, and explain it the first time. | Secure Enclave (unexplained), Keychain, hardware key store, enclave |
| **your device's secure storage** | Plain replacement for Keychain when an error or explanation must mention where keys are kept. | keychain (unexplained) |
| **export passphrase** | The 15-character-or-longer phrase you create to lock an encrypted export. One word: "passphrase," to keep it distinct from your device passcode. | password, PIN, passcode |
| **encrypted export** | A file locked with your export passphrase. You choose where to save or share it. Only someone who knows the passphrase can open it. If you lose the passphrase, the export cannot be recovered. | cloud backup, iCloud backup, synced copy, secure link, automatic backup |
| **export** / **import** | **Export:** make an encrypted copy to save or share yourself. **Import:** bring data from an exported file into MedVault. | sync, upload, download, transfer to cloud, restore from iCloud |
| **local reminders** | Dose and refill reminders that are scheduled on your device only. | push notifications, alerts from our server, remote notifications |
| **reminder** / **notification** | Use "reminder" for a MedVault dose or refill message. Use "notification" only when talking about iPhone notification settings (for example, "Allow notifications"). | ping, alert (as a MedVault feature name), push |
| **no recovery** | State the fact plainly: "There is no way to recover your vault without your device passcode." MedVault has no account, no reset, and no recovery service. | forgot password link, reset account, recover your data, contact support to restore |
| **summary for your clinician** | The plain-text or PDF summary you make yourself to share with a clinician. It is not encrypted; warn before sharing. | doctor PDF, clinical report, medical record export |

Notes on honest security copy:

- **Do not say "your data never leaves your device."** An encrypted export leaves
  the device when the user shares it. Say: "MedVault keeps your record on this
  device. Nothing is sent to a server. Data leaves only when you export and share
  it yourself."
- **State the limits when you state the protection.** Good pairing: "Your data is
  encrypted when it is stored on this device, and MedVault is locked with your
  device passcode. MedVault cannot protect your data if someone knows your device
  passcode, can unlock your device, or has a modified device."
- **Removing the device passcode deletes the vault.** Say it plainly before the
  first medication is entered: removing the device passcode permanently deletes
  the vault key and the MedVault data. An encrypted export is the only way to move
  data to another device.

---

## 3. Medication and logging terms

MedVault records and reminds. It never tells the user what to take, when to take
it, or whether a medication is safe for them.

| Use this | What it means (plain version) | Avoid in UI |
| --- | --- | --- |
| **medication** | A drug the user records in MedVault. | med, drug (as a casual label), prescription item |
| **dose** | The amount taken at one time (for example, "5 milligrams" or "1 tablet"). | dosage amount, hit, serving |
| **scheduled dose** | One time a dose is due on the schedule. This is the user-facing word for an internal "occurrence." | occurrence, instance, event, slot, task |
| **schedule** | When doses are due (times, days, and timing rules). | regimen, posology, dosing protocol |
| **schedule change** | A new version of a schedule that leaves earlier history intact. | revision, version, edit history |
| **as needed** | A dose the user takes only when they decide they need it, without fixed times. **Always "as needed," never "PRN" in UI.** | PRN, p.r.n., when required, ad hoc |
| **supply** | How much medication the user has on hand, counted by the user. | inventory, stock level, quantity remaining (as a label) |
| **refill** | Adding more medication to the supply count. | replenish, top up |
| **log** | Record that a scheduled dose was taken, skipped, or partial. | chart, track, check off, mark compliance |
| **taken** / **skipped** / **partial** | The three neutral outcomes the user can log. Skipping is a normal, valid choice. | missed, failed, ignored, cheated, partial failure |
| **undo** | Reverse the last log within the undo window, restoring the supply count and reminder. | cancel log, revert mistake, take back |
| **not yet logged** | A due dose with no entry. Use this instead of "missed" in user-facing copy. | missed, overdue dose, missed dose, lapse |
| **logged late** | A dose logged after its scheduled time. State the timing as a fact. | you were late, late again, behind |
| **dose history** | The list of past logs. User-facing replacement for "adherence records." | adherence history, compliance log, score |
| **your totals** / **Taken Rate**, **On-Time Rate**, **Coverage** | Named statistics. Always show counts first and define the name in plain words where it appears. | adherence score, compliance percentage, grade, rating |
| **detailed notifications** | Internal feature name for showing medication names and doses on the lock screen. In UI, describe the effect instead: "Show medication names and doses on the lock screen." | rich notifications, previews, detailed alerts |
| **snooze** | A notification action that reminds the user again later, up to 3 times per scheduled dose. | remind me later (as the action label; keep "Snooze") |
| **your clinician or pharmacist** | The people to ask about medications, schedules, side effects, or what to do about a dose. Field labels may say "Prescriber" and "Pharmacy." | your doctor (as the only option), healthcare provider (jargon), expert |

---

## 4. Units: spell them out

Spell out every unit in every user-facing string: labels, summaries, notifications,
errors, accessibility labels, and exported text.

- **Write:** "5 milligrams", "2 tablets", "1 capsule", "10 milliliters", "2 puffs",
  "1 patch", "3 drops", "5 units".
- **Never write:** "5mg", "5 mg", "500mcg", "500 mcg", "5mL", "2 tabs", "1 cap",
  "10ml". In particular, never use "mcg" or "μg"; write **micrograms**.
- Put a space between the number and the unit: "5 milligrams", not "5milligrams".
- Keep the user's full precision. Do not round or drop decimals: "0.5 milligrams",
  not ".5 milligrams" or "1 milligram".
- Use Arabic numerals for doses and counts ("2 tablets", "24 of 27 doses").
- Use the device locale for date, time, decimal, and list formatting; the US English
  examples in this file are illustrative.

---

## 5. No Latin abbreviations in UI

Latin and clinical abbreviations are never shown to users. If a stored or imported
value uses one, map it to plain words before display.

| Never show | Say this instead |
| --- | --- |
| PRN, p.r.n. (pro re nata) | as needed |
| QD, q.d., QAM, QPM | once a day / every morning / every evening |
| BID, b.i.d. | twice a day |
| TID, t.i.d. | three times a day |
| QID, q.i.d. | four times a day |
| QOD, q.o.d. | every other day |
| QHS, HS, h.s. | at bedtime |
| Q4H, Q6H, Q8H, Q12H | every 4 / 6 / 8 / 12 hours |
| Q1H | every hour |
| QWK | once a week |
| BIW / TIW | twice a week / three times a week |
| AC, a.c. | before meals |
| PC, p.c. | after meals |
| PO, p.o., per os | by mouth |
| SL, s.l. | under the tongue |
| STAT | right away |
| NPO | nothing by mouth |
| Rx | prescription |
| OTC | over-the-counter (or "sold without a prescription") |
| Dx / Hx / Tx | diagnosis / history / treatment (avoid unless the user asks for them) |
| e.g. / i.e. / etc. | for example / that is / and more (or end the list) |

Do not show Latin abbreviations as "short examples" or in helper text either.

---

## 6. Counts-first statistics phrasing

SPEC §4 and §11 require named definitions and counts first. Follow these rules for
every statistic, summary, chart label, and accessibility string.

1. **Lead with counts, not a percent.** Put the count comparison first and the
   percentage (if shown at all) after it, never alone.
2. **Name the definition next to the number.** The headline is **Taken Rate**.
   Secondary statistics are **On-Time Rate** and **Coverage**, each with a plain
   definition where it appears.
3. **Name the time window.** Say "in the last 7 days," "since you started," or the
   exact date range. Never show a bare number with no range.
4. **Exclude as-needed doses from the headline, and say so.** Use: "As-needed doses
   are not included in this rate."
5. **Partial doses count as taken in Taken Rate** because a partial outcome is
   logged as taken plus partial over due. Say "including partial doses" when the
   distinction matters.
6. **Exclude future, held, before-start, and after-end doses from the due count.**
   Do not explain the math in UI; just do not count them.
7. **No bare "0%" or "you failed" empty states.** Say what happened: "No scheduled
   doses were due in the last 7 days."
8. **No grades, scores, letter marks, streaks, rankings, or good/bad colors tied to
   totals.** State facts and counts.

Approved patterns:

- "**Taken Rate:** 24 of 27 scheduled doses logged in the last 7 days (89%)."
  Add the plain definition: "Taken Rate counts doses you marked taken or partial
  out of the scheduled doses due."
- "**On-Time Rate:** 20 of 27 scheduled doses logged on time in the last 7 days."
- "**Coverage:** 24 of 27 scheduled doses logged in the last 7 days."
- "24 of 27 scheduled doses logged in the last 7 days. As-needed doses are not
  included in this rate."
- "No scheduled doses were due in the last 7 days."

Avoid: "You're 89% adherent," "Great week — 100%!", "2 doses missed," "Streak:
5 days."

---

## 7. Banned shame and streak vocabulary

MedVault does not use streaks, shame, guilt, praise pressure, or a good/bad
judgment about the user's choices. Skipping a dose is neutral. These words and
phrases must not appear in user-facing copy, notification text, accessibility
labels, or feature names.

| Banned | Why | Use instead |
| --- | --- | --- |
| streak, streak broken, keep your streak, don't break your streak, chain, combo | Turns logging into a game that punishes normal life. | state the count and time window |
| perfect week, perfect record, 100% club, clean week, clean streak | Praise pressure and shame in one phrase. | "5 of 5 scheduled doses logged this week." |
| compliant, non-compliant, compliance, adherence, adherence score, adherence rate | Clinical and judgmental; treats the user as a case. | "dose history," "Taken Rate," counts first |
| failed, failure, fell off, slipped, cheated, cheated day, blew it, ruined, messed up, gave up, quit, lazy | Blames the user. | "not yet logged," "no entry yet," "Skipped" |
| missed, missed dose, overdue, you forgot, forgot to take, lapse | Shame label; also pushes the app toward advice. | "not yet logged," "no entry yet," "scheduled for 8:00 AM" |
| should, must, need to, have to, don't forget, remember to, make sure you | Commands and nagging. | neutral facts: "A scheduled dose is due," "Scheduled for 8:00 AM" |
| good job, great job, well done, congrats, awesome, proud of you, you're doing great | Praise makes a normal skipped or late day feel like failure. | neutral confirmation: "Dose logged," "Undone" |
| good, bad, good week, bad week, wrong, careless, irresponsible, unhealthy | Moral judgment about the user. | counts and facts only |
| sorry, unfortunately, oops, whoops | False sympathy or cuteness about the user's choices. | plain state and next step |
| warning, danger, risk, you're at risk, too late, last chance | Scary medical framing where the app is only reminding. | plain fact: "Supply may run out in about 3 days," "Refill is due" |
| clean, dirty, abuse, addict (about the user) | Stigmatizing. | name the medication or dose factually |

System errors follow the same no-blame rule: describe what happened, what is true
now, and what to do next. Say "Unlocking didn't work. Try again," not "You entered
the wrong passcode" or "Error 42." Never expose internal names, tags, or raw OS
errors. Example: "MedVault couldn't open your vault. Your data stays locked.
Nothing was changed."

---

## 8. Claims MedVault never makes

These are hard boundaries, not style preferences.

### No medical advice
MedVault records, reminds, and logs only. Copy must never tell the user to take,
skip, change, or combine a dose; never say a dose is safe or unsafe; never suggest
what a symptom means; and never imply the app can replace a clinician.

- **Never:** "Take it now," "You can skip this dose," "Double up," "It's safe to
  take with...," "This dose is too high," "You should call your doctor" (as app
  advice).
- **If a safety direction is needed**, point to a person: "If you think you may
  have taken the wrong dose, contact your clinician, pharmacist, or poison control
  promptly."

### No drug-interaction claims
MedVault does not check interactions in v1 and does not imply that it does. Never
say or hint that MedVault screens, checks, warns about, flags, prevents, or has
information about drug interactions or side effects.

- **Say plainly where the topic comes up:** "MedVault does not check interactions.
  Ask your prescriber or pharmacist." (The README disclaimer uses this wording.)
- **Never:** "No interactions found," "MedVault checks your medications,"
  "Interaction warning," "Safe combination."

### No compliance, legal, or certification guarantees
Never claim that MedVault is HIPAA compliant, GDPR compliant, FDA approved,
medical-grade, certified, audited, legally binding, or "compliant" with any rule or
standard. Never promise that it meets a legal duty. State facts about how the app
works instead.

- **Never:** "HIPAA compliant," "FDA cleared," "100% compliant," "legally secure,"
  "guaranteed private."
- **Instead, facts:** "MedVault has no accounts, no servers, and no tracking."

### No security overclaims
Do not say unhackable, 100% secure, military-grade, bank-level, anonymous,
untraceable, "your data can never be accessed," or "we protect you from anyone."
Do not imply protection against a compromised device, someone who knows the device
passcode or can unlock the device, or coerced unlock. State what is true and name
the limit.

- **Allowed, scoped facts:** "Your data is encrypted when it is stored on this
  device." "MedVault starts locked and uses your device passcode or face or finger
  unlock." "There is no network code, so nothing is sent to a server."
- **Paired with the limit:** "MedVault protects your data when the app is locked on
  this device. It cannot protect data if someone knows your device passcode or can
  unlock your device."

### No recovery, sync, or account promises
MedVault has no accounts, no servers, no iCloud sync, no caregiver sync, and no
recovery service. Never use sign-in, sync, cloud backup, or password-reset language.
An encrypted export the user saves and shares is the only way to move data to
another device. Lost export passphrase means lost export, permanently.

### No unverified feature claims
Do not describe a feature before it ships. Do not promise future features (for
example, an interaction checker, HealthKit import, or cloud sync). Docs and store
copy must match the build.

---

## 9. Applied to all v1 strings

This register audits every user-facing string in the v1 codebase as of issue #23.
It is the application record for the glossary. **This docs-only change does not edit
Swift files.** Strings marked **OK** already follow the glossary. Strings marked
**Revise** already follow the rules in this file as the target copy and are queued
for a later copy-only change alongside UI work (the suggested replacement is given
here so that change is mechanical). New strings must follow this glossary from day
one.

### Lock gate and app shell (`MedVault/App/`, `MedVault/Vault/`)

| Source | Current string | Status / plain-language note |
| --- | --- | --- |
| `LockGateView.swift` | "MedVault is locked" | OK |
| `LockGateView.swift` | "Unlock to view your medication record." | OK |
| `LockGateView.swift` | "Your vault is protected by your device passcode. If you remove your device passcode, the vault key is permanently deleted and your MedVault data is lost. An encrypted export is the only way to move your data to another device." | OK — honest scope, no overclaim, plain sentences. |
| `LockGateView.swift` | "Creating…" | OK |
| `LockGateView.swift` | "Create Vault" | Revise: sentence case → "Create vault". |
| `LockGateView.swift` | "Unlocking…" | OK |
| `LockGateView.swift` | "Try Again" | Revise: sentence case → "Try again". |
| `LockGateView.swift` | "Unlock" | OK |
| `LockGateView.swift` | "Set a device passcode to use MedVault." | OK |
| `LockGateView.swift` | "MedVault could not verify your device passcode. Your data stays locked." | OK |
| `LockGateView.swift` | "Unlocking didn’t work. Try again." | OK |
| `LockGateView.swift` | "Face or finger unlock is locked. Use your device passcode to unlock." | Revise: awkward "unlock is locked" → "Face or finger unlock is locked for now. Use your device passcode to unlock." |
| `LockGateView.swift` | "Unlocking isn’t available right now. Your data stays locked." | OK |
| `LockGateView.swift` | "MedVault couldn’t open your vault. Your data stays locked — nothing was changed." | OK |
| `TodayView.swift` | "Nothing scheduled today" | OK |
| `TodayView.swift` | "Your medications and doses will appear here." | OK |
| `TodayView.swift` | "Today" | OK (screen title) |
| `PrivacyCoverView.swift` | "MedVault" (text and accessibility label) | OK |
| `VaultLockController.swift` | "Unlock MedVault to view your medication record." | OK (system unlock prompt) |
| `VaultLockController.swift` | "Create your MedVault vault. Your device passcode protects your vault key." | Revise: redundant "MedVault vault" → "Create your vault. Your device passcode protects your vault key." |
| `Info.plist` | "MedVault uses Face ID to unlock your medication record." | OK (`NSFaceIDUsageDescription`) |
| `Info.plist` | "MedVault" | OK (`CFBundleDisplayName`) |

### Notifications (`MedVault/Scheduler/NotificationContentFactory.swift`)

| Current string | Status / plain-language note |
| --- | --- |
| "MedVault reminder" (generic dose title) | OK — generic, no medication name or dose. |
| "A scheduled dose is due. Tap to view." | OK |
| "MedVault reminder" (generic refill title) | OK |
| "A refill is due. Tap to view." | OK |
| "Medication names and doses will appear on your lock screen, where anyone holding your phone can see them. MedVault recommends keeping detailed notifications off." | Revise: replace internal feature name "detailed notifications" with the effect → "Medication names and doses will show on your lock screen, where anyone holding your phone can see them. Leave this off unless you need it." |
| "Snooze" (action) | OK — glossary term; max 3 per scheduled dose. |
| "Open MedVault" (action) | OK |

### Vault error messages (`MedVault/Vault/VaultError.swift`)

All error messages hide key material and raw OS errors. Those that expose internal
security terms are flagged so the next copy pass replaces them with plain words
from §2.

| Current string | Status / plain-language note |
| --- | --- |
| "Set a device passcode to create your vault. Your passcode protects all of your keys: removing it later permanently deletes your vault, and there is no recovery." | Revise: "keys" is plural jargon → "Set a device passcode to create your vault. Your device passcode protects your vault. If you remove your passcode later, your vault is permanently deleted and cannot be recovered." |
| "This device already has a vault. For your safety, it cannot be overwritten." | OK |
| "No vault exists on this device yet." | OK |
| "This device’s Secure Enclave is unavailable, so a vault cannot be created here. MedVault never falls back to a software key." | Revise: "Secure Enclave" and "software key" are technical → "This device’s built-in security hardware isn’t available, so a vault can’t be created here. MedVault won’t use a less secure kind of key." |
| "A vault key already exists on this device. Nothing was changed." | OK |
| "Your vault key is no longer available on this device. Your encrypted data cannot be unlocked here, and nothing was overwritten." | OK |
| "Unlock was not completed. Your vault is still locked." | Revise (minor): passive → "Unlocking didn’t finish. Your vault is still locked." |
| "Your vault could not be unlocked because its key did not verify. Nothing was changed." | Revise (minor): "did not verify" is technical → "Your vault couldn’t be unlocked because its key didn’t match. Nothing was changed." |
| "Your vault is locked." | OK |
| "The device keychain could not be reached. Your vault is still locked and nothing was changed." | Revise: "keychain" is technical → "MedVault couldn’t reach your device’s secure storage. Your vault is still locked and nothing was changed." |
| "Your vault key did not verify. Nothing was changed." | Revise (minor): "didn’t match" is plainer → "Your vault key didn’t match. Nothing was changed." |

No current v1 string uses Latin abbreviations, abbreviations for units, shame or
streak vocabulary, medical advice, interaction claims, compliance claims, or
security overclaims.

---

## 10. Copy review checklist

Before a PR that adds or changes any user-facing string is approved, check:

- [ ] Terms match this glossary exactly (one term for one thing).
- [ ] Units are spelled out with a space and a numeral ("5 milligrams",
      "1 tablet"); no "mcg", "μg", "mg", "mL", or "tabs".
- [ ] No Latin abbreviations (PRN, QD, BID, TID, QID, HS, AC, PC, PO, STAT, etc.).
- [ ] Reading level target is grade 6–8: short sentences, common words, active
      voice, "you," terms defined on first use.
- [ ] Statistics show counts first, name the definition (Taken Rate, On-Time Rate,
      Coverage), name the time window, and state that as-needed doses are excluded
      from the headline.
- [ ] No banned shame or streak vocabulary from §7; errors describe what happened
      without blame.
- [ ] No medical advice, no interaction-checking claim, no compliance or legal
      guarantee, no security overclaim, no unverified or future feature promise.
- [ ] Sentence case for buttons, labels, and headings; proper names capitalized.
- [ ] Destructive or dose-changing actions name the exact item and change, and say
      when an action cannot be undone.
- [ ] VoiceOver reads each element as a complete, plain sentence; accessibility
      labels follow the same glossary and never hide information that sighted
      users see.
- [ ] If the copy introduces a new concept, add its term to this glossary in the
      same PR.

If a string needs a new term, add the term here first, or in the same PR, so the
glossary stays the single source of truth.
