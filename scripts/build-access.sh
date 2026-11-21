#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ $# -gt 1 || ($# -eq 1 && "$1" != "--install") ]]; then
  printf 'Usage: %s [--install]\n' "$0" >&2
  exit 1
fi
swift test
swift build -c release --product latch-access
BIN="$(swift build -c release --show-bin-path)"
APP="$ROOT/dist/Latch for Agents Access.app"
mkdir -p "$APP/Contents/MacOS"
cp "$BIN/latch-access" "$APP/Contents/MacOS/LatchForAgentsAccess"
cp "$ROOT/Resources/AccessInfo.plist" "$APP/Contents/Info.plist"
codesign --force --options runtime --sign "${LATCH_SIGNING_IDENTITY:--}" "$APP"
codesign --verify --strict --verbose=2 "$APP"
plutil -lint "$APP/Contents/Info.plist"
if [[ "${1:-}" == "--install" ]]; then
  DEST="$HOME/Applications/Latch for Agents Access.app"
  CLI="$HOME/.local/bin/latch-access"
  # Never silently replace a permission-bearing binary or touch an existing installation.
  if [[ -e "$DEST" || -L "$DEST" || -e "$CLI" || -L "$CLI" ]]; then
    printf 'Installation exists. Review and authorize an explicit helper upgrade.\n' >&2
    exit 1
  fi
  mkdir -p "$HOME/Applications" "$HOME/.local/bin"
  ditto "$APP" "$DEST"
  ln -s "$DEST/Contents/MacOS/LatchForAgentsAccess" "$CLI"
  printf 'Installed %s\n' "$DEST"
fi
