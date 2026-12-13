# Security Policy

## Status

MedVault is in early development — spec in progress — and has not been released. Security details below describe the intended design; they will be hardened as the spec and implementation land.

## Threat model

The full threat model will live in `SPEC.md` once that document is added to this repository. Until then, the summary in this file and the README's security principles are the authoritative public description of the intended design.

## Design commitments

- **No networking code, by design.** The app contains no networking code: there are no accounts, no servers, no backend, no iCloud sync, and no analytics or third-party SDKs. This is an architectural commitment, not a configuration setting — reviewers should treat any future networking code as a design break requiring explicit justification in `SPEC.md`.
- **On-device encryption.** Data is encrypted at rest, with keys in the Keychain using `ThisDeviceOnly` accessibility and biometric gating (Face ID / passcode app lock).
- **Local-only notifications.** Reminders use local notifications only; no remote push service is involved.
- **Explicit export.** Data leaves the device only via passphrase-encrypted export through the share sheet, initiated by the user.

## Reporting a vulnerability

For now, please report security issues by filing a GitHub issue in this repository. There is no private security email yet; do not report vulnerabilities by email, and please do not include sensitive personal or medical information in any report.

If someone's safety is at immediate risk, contact local emergency services or your clinician/pharmacist rather than filing an issue.
