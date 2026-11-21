#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
APP="$HOME/Applications/Latch for Agents.app"
LABEL="com.ronintechnologies.LatchForAgents"
PLIST="$HOME/Library/LaunchAgents/$LABEL.plist"
SUPPORT="$HOME/Library/Application Support/LatchAgents"
if [[ ! -x "$ROOT/dist/Latch for Agents.app/Contents/MacOS/LatchForAgents" ]]; then
    echo "Run scripts/build.sh first." >&2
    exit 1
fi
# Do not overwrite an installed security tool or interrupt its protection silently.
for destination in "$APP" "$HOME/.local/bin/latchctl" "$PLIST"; do
    if [[ ! -e "$destination" && ! -L "$destination" ]]; then
        continue
    fi
    echo "An installation path already exists. Use a separate macOS account for this preview." >&2
    exit 1
done
umask 077
mkdir -p "$HOME/Applications" "$HOME/.local/bin" "$HOME/Library/LaunchAgents" "$SUPPORT"
if [[ -L "$SUPPORT" || ! -O "$SUPPORT" ]]; then
    echo "The Latch for Agents support directory is unsafe." >&2
    exit 1
fi
chmod 700 "$SUPPORT"
ditto "$ROOT/dist/Latch for Agents.app" "$APP"
install -m 755 "$ROOT/dist/latchctl" "$HOME/.local/bin/latchctl"
export LATCH_INSTALLED_APP="$APP" LATCH_AGENT_PLIST="$PLIST" LATCH_SUPPORT="$SUPPORT"
python3 - <<'PY'
import os, plistlib
app = os.environ['LATCH_INSTALLED_APP']
support = os.environ['LATCH_SUPPORT']
config = {
    'Label': os.path.basename(os.environ['LATCH_AGENT_PLIST']).removesuffix('.plist'),
    'ProgramArguments': [app + '/Contents/MacOS/LatchForAgents'],
    'RunAtLoad': True,
    'KeepAlive': {'SuccessfulExit': False},
    'ThrottleInterval': 5,
    'ProcessType': 'Interactive',
    'LimitLoadToSessionType': 'Aqua',
    'StandardOutPath': support + '/service.log',
    'StandardErrorPath': support + '/service-error.log',
}
with open(os.environ['LATCH_AGENT_PLIST'], 'wb') as file:
    plistlib.dump(config, file)
PY
plutil -lint "$PLIST"
launchctl bootstrap "gui/$(id -u)" "$PLIST"
printf '\nInstalled %s\nChoose your initial passcode in the Latch for Agents window on this Mac.\n' "$APP"
