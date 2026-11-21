#!/bin/bash
# Run the desktop suite in a dedicated macOS test account.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
# The suite drives the current desktop. Require an active, unlocked console.
swift -e 'import AppKit; guard let session = CGSessionCopyCurrentDictionary() as? [String: Any], session["kCGSSessionOnConsoleKey"] as? Bool == true, (session["kCGSSessionUserIDKey"] as? NSNumber)?.uint32Value == getuid(), session["CGSSessionScreenIsLocked"] as? Bool != true else { fputs("Run the desktop suite from an unlocked local test account.\n", stderr); exit(1) }'
umask 077
mkdir -p .build/e2e-results
if ! mkdir .build/e2e-run.lock 2>/dev/null; then
    echo 'Another UI suite owns the desktop. If a previous run was killed, check its processes before removing .build/e2e-run.lock.' >&2
    exit 1
fi
RUN="$(date +%Y%m%d-%H%M%S)"
TEST_PID=''
AWAKE_PID=''
restore() {
    if [[ -n "$TEST_PID" ]] && kill -0 "$TEST_PID" 2>/dev/null; then
        kill "$TEST_PID" 2>/dev/null || true
        wait "$TEST_PID" 2>/dev/null || true
    fi
    if [[ -n "$AWAKE_PID" ]]; then kill "$AWAKE_PID" 2>/dev/null || true; fi
    # Kill only the separate test processes, never Messages or a production app.
    pkill -U "$(id -u)" -x LatchE2E 2>/dev/null || true
    pkill -U "$(id -u)" -x LatchFixture 2>/dev/null || true
    pkill -U "$(id -u)" -x LatchFixtureTwo 2>/dev/null || true
    rmdir .build/e2e-run.lock 2>/dev/null || true
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
python3 scripts/generate-e2e-project.py
xcodebuild build-for-testing -project LatchE2E.xcodeproj -scheme LatchE2E \
    -destination 'platform=macOS' -derivedDataPath .build/e2e \
    LATCH_E2E_UID="$(id -u)" -parallel-testing-enabled NO > ".build/e2e-results/$RUN-build.log" 2>&1
REGISTER=/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister
for product in LatchE2E LatchFixture LatchFixtureTwo; do
    "$REGISTER" -f "$ROOT/.build/e2e/Build/Products/Debug/$product.app"
done
FILTER=()
if [[ "${LATCH_E2E_INCLUDE_MESSAGES:-0}" != 1 ]]; then
    FILTER+=('-skip-testing:LatchUITests/LatchUITests/testMessagesCannotBeAccessedAfterClickingLockEverythingWithoutPassword')
fi
xcodebuild test-without-building -project LatchE2E.xcodeproj -scheme LatchE2E \
    -destination 'platform=macOS' -derivedDataPath .build/e2e \
    -parallel-testing-enabled NO -resultBundlePath ".build/e2e-results/$RUN.xcresult" \
    ${FILTER[@]+"${FILTER[@]}"} "$@" > ".build/e2e-results/$RUN-test.log" 2>&1 &
TEST_PID=$!
# Keep the display awake only for this run. This never unlocks a manually locked session.
caffeinate -di -w "$TEST_PID" &
AWAKE_PID=$!
echo "UI tests running as $TEST_PID. Log: $ROOT/.build/e2e-results/$RUN-test.log"
RESULT=0
wait "$TEST_PID" || RESULT=$?
TEST_PID=''
xcrun xcresulttool get test-results summary --path ".build/e2e-results/$RUN.xcresult" \
    --compact > ".build/e2e-results/$RUN-summary.json" 2>/dev/null || true
echo "UI test results: $ROOT/.build/e2e-results/$RUN.xcresult"
exit "$RESULT"
