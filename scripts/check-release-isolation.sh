#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$ROOT/dist/Latch for Agents.app"
ID=$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$APP/Contents/Info.plist")
[[ "$ID" == com.ronintechnologies.LatchForAgents ]] || { echo 'Unexpected production bundle ID' >&2; exit 1; }
for marker in --e2e-run test-vault.json 'The E2E target requires'; do
    if strings "$APP/Contents/MacOS/LatchForAgents" | grep -F -- "$marker" >/dev/null; then
        echo 'Production binary contains test-only runtime configuration' >&2
        exit 1
    fi
done
codesign --verify --strict "$APP"
echo 'Production bundle identity, signature, and absence of test-only runtime switches: PASS'
