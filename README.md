# MedVault (working title)

MedVault is a free, open-source medication tracking app for iPhone and iPad, built natively in Swift/SwiftUI for iOS 26+. It helps you keep a private, on-device record of your medications and doses — with no accounts, no servers, and no tracking, ever.

> **Status: early development — spec in progress.** The app has not been released yet, and there is no Xcode project in this repository yet. The specification is being written first; scaffolding will follow in a separate step.

## Security principles

Security and privacy are the product, not a feature toggle:

- **On-device only** — all data stays on your iPhone/iPad. No accounts, no servers, no backend, and no iCloud sync.
- **Zero network code** — the app contains no networking code by design. Nothing to phone home, leak, or be breached on a server.
- **No third-party SDKs or analytics** — no tracking SDKs, no analytics, no ads. Everything ships in the app binary itself.
- **Encryption at rest** — sensitive data is encrypted at rest, with keys protected by the Keychain using `ThisDeviceOnly` accessibility and biometric gating.
- **App lock** — Face ID / passcode app lock gates access to the app.
- **Local notifications only** — dose reminders use local notifications; nothing is scheduled or sent through a remote push service.
- **Passphrase-encrypted export** — exports are passphrase-encrypted and leave the device only when you share them yourself via the share sheet.

See [SECURITY.md](SECURITY.md) for the current security posture. The full threat model will live in `SPEC.md` once that document lands.

## Medical disclaimer

MedVault is **not medical advice**. It does not diagnose, treat, or recommend any medication or dosage. In v1 it explicitly **does not check drug interactions** (and may never). Always consult your clinician and pharmacist about your medications, their interactions, and your schedule, and do not rely on this app in place of professional medical advice. If you think you may have taken the wrong dose, contact your clinician, pharmacist, or poison control promptly.

## License

Licensed under the [Apache License, Version 2.0](LICENSE). You may use, modify, and distribute the software under the terms of that license; see the `LICENSE` file for the full text.
