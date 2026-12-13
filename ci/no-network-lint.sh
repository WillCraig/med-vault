#!/usr/bin/env bash
# No-network lint gate for MedVault (SPEC: on-device only, zero network code).
#
# Fails the build if any app or test source contains:
#   - URLSession usage
#   - NWConnection / Network framework imports
#   - CFNetwork or WebKit imports
#   - analytics SDK imports (or any import whose module name contains "Analytics")
# It also fails if the resolved Swift package graph contains any dependency,
# since the app must ship with no third-party SDKs at all.
set -euo pipefail

repo_root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$repo_root"

fail=0

# Source directories that ship (or test) the app. This script lives under ci/
# and intentionally contains the banned patterns, so it is not scanned itself.
scan_dirs=(MedVault MedVaultTests MedVaultUITests SecurityRegressionTests)

existing_dirs=()
for d in "${scan_dirs[@]}"; do
    [ -d "$d" ] && existing_dirs+=("$d")
done

if [ "${#existing_dirs[@]}" -gt 0 ]; then
    # Banned tokens / patterns. Keep these in sync with SPEC's
    # "zero network code, no third-party SDKs" decision.
    pattern='URLSession|NWConnection|CFNetwork|import[[:space:]]+(Network|WebKit|CFNetwork)([[:space:]]|;|$)|import[[:space:]]+[^ ]*Analytics|import[[:space:]]+(Firebase|Mixpanel|Amplitude|Segment|AppsFlyerLib|Flurry|Countly|TelemetryDeck|Sentry|GGLAnalytics|GoogleAnalytics)'

    echo "No-network lint: scanning ${existing_dirs[*]} ..."
    # shellcheck disable=SC2086
    if grep -RnE "$pattern" \
        --include='*.swift' --include='*.m' --include='*.mm' --include='*.h' \
        --exclude-dir=.build \
        "${existing_dirs[@]}"; then
        echo "::error::No-network lint FAILED: banned network/analytics code found (see lines above)."
        fail=1
    fi
else
    echo "No-network lint: no source directories found to scan."
fi

# No third-party dependencies: Package.resolved must have zero pins.
resolved_file="MedVault.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"
if [ -f "$resolved_file" ] && grep -q '"identity"' "$resolved_file"; then
    echo "::error::No-network lint FAILED: $resolved_file declares package dependencies; MedVault must have none."
    fail=1
fi

if [ "$fail" -ne 0 ]; then
    exit 1
fi

echo "No-network lint: PASSED (no network code, no analytics imports, no package dependencies)."
