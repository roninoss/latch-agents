#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
swift test
swift build -c release
BIN="$(swift build -c release --show-bin-path)"
APP="$ROOT/dist/Latch for Agents.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources" "$ROOT/dist/LatchForAgents.iconset"
cp "$BIN/LatchForAgents" "$APP/Contents/MacOS/LatchForAgents"
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
swift "$ROOT/scripts/make-icon.swift" "$ROOT/dist/LatchForAgents.iconset"
iconutil -c icns "$ROOT/dist/LatchForAgents.iconset" -o "$APP/Contents/Resources/LatchForAgents.icns"
cp "$BIN/latchctl" "$ROOT/dist/latchctl"
# Supply a personal Developer ID identity for distribution. Local builds use ad hoc signing.
codesign --force --options runtime --sign "${LATCH_SIGNING_IDENTITY:--}" "$APP"
codesign --force --options runtime --sign "${LATCH_SIGNING_IDENTITY:--}" "$ROOT/dist/latchctl"
codesign --verify --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
printf '\nBuilt %s\n' "$APP"
