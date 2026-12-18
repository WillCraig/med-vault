# Contributing to MedVault

Thanks for helping with MedVault. The project is on-device only: no network
code, no third-party SDKs or dependencies, and no analytics. Run
`bash ci/no-network-lint.sh` before opening a pull request, and keep all app
and test code working from a plain `git clone` with no extra packages.

## Test hygiene

MedVault's test suites must stay deterministic, parallel-safe, and free of
real-world health data. Test hygiene is a release requirement, not a nice to
have.

### Synthetic data only

- **Never commit real or realistic personal health information.** Do not use
  real patient names, medication names prescribed to a real person, doses,
  prescriber notes, dates of birth, MRNs, emails, phone numbers, addresses, or
  screenshots from a real device.
- Use obviously synthetic fixtures: sentinel strings such as `ExampleMed`,
  `SentinelMedicationXYZ`, or `SYNTHETIC-...`; fixed UUIDs only as inert test
  inputs; fixed epoch timestamps such as `1_700_000_000`; and generated
  ciphertext/keys in tests.
- Store fixtures only in temporary directories created per test and removed
  when the test finishes.

### No wall-clock or sleep assertions

- **Do not use `sleep`, `Task.sleep`, `usleep`, `nanosleep`, or timer-based
  waits to synchronize tests.** Do not assert on real elapsed time, wall-clock
  dates, `ContinuousClock`, `CACurrentMediaTime`, or `Date()`.
- Inject time through the existing `now:` closures and pass fixed `Date`
  values. Use deterministic handshakes (continuations, cooperative yields, or
  fake recorders) for async coordination.
- UI tests may use `waitForExistence(timeout:)` to wait for a screen element
  to appear or disappear. That is a readiness timeout, not an assertion about
  elapsed time; do not tighten it into a timing-sensitive check.
- Timeouts that can flake are test bugs. Fix them using existing seams; if a
  deterministic wait needs a new production seam, open an issue rather than
  adding production code from a test-hygiene change.

### Parallel-safety rules

The suites must pass when XCTest distributes tests across multiple simulator
clones. Each test must be independent of execution order and of other tests:

- **Unique temporary directories per test**, for example
  `FileManager.default.temporaryDirectory.appendingPathComponent("...-\(UUID().uuidString)")`,
  with cleanup in `defer`.
- **Unique `UserDefaults` suites per test** (a UUID-based `suiteName`) if a
  test must write defaults. Never mutate `UserDefaults.standard`; production
  stores must not write defaults at all. Tests that verify production code
  leaves `UserDefaults.standard` untouched may read it without writing.
- **Unique Keychain services, access groups, or item identifiers per test**
  whenever a test writes Keychain items. Tests that exercise production
  fail-closed paths without writing are fine, but must not depend on a clean
  Keychain left by another test.
- **Unique notification identifiers, file names, and other persistent keys**
  per test or occurrence fixture.
- No shared mutable global/static test state and no assumptions that another
  test ran first or cleaned up after itself. Construct all fakes and fixtures
  locally inside each test.

### Quarantine policy for disabled tests

Do not leave a failing test disabled indefinitely. Any test that is disabled,
commented out, marked skipped unconditionally, or quarantined must carry:

1. a **linked issue** (for example `Quarantine: #25`) describing the failure
   and the fix,
2. a named **owner** responsible for resolving or re-enabling it, and
3. an **expiry no later than one release** after the disable date (a specific
   release or date).

The test must be re-enabled or removed by that expiry. A quarantine without
all three items should be rejected in review. Conditional `XCTSkip` for a
genuinely unsupported environment (for example, a simulator-only assertion on
Enclave hardware) must name the tracking issue in the skip reason or adjacent
comment and must never hide a failure on a supported environment.
