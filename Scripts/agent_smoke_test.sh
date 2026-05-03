#!/usr/bin/env bash
# Scripts/agent_smoke_test.sh
#
# End-to-end driver lifecycle test:
#   1. Install ChorusAudio.driver
#   2. Verify it appears in system audio device list
#   3. Verify Core Audio properties are queryable
#   4. Uninstall
#
# Exits 0 if all OK. Non-zero with a clear failure message otherwise.
# Used to verify Phase 1 DoD.
#
set -e

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER_BUNDLE="$ROOT/build/ChorusAudio.driver"

if [ ! -d "$DRIVER_BUNDLE" ]; then
    echo "FAIL: $DRIVER_BUNDLE not found. Run build.sh first."
    exit 1
fi

cleanup() {
    echo "==> Cleaning up..."
    "$ROOT/Scripts/uninstall.sh" >/dev/null 2>&1 || true
}
trap cleanup EXIT

echo "==> Installing driver..."
"$ROOT/Scripts/install.sh" >/dev/null

echo "==> Waiting for coreaudiod settle (3s)..."
sleep 3

echo "==> Checking device visibility..."
if ! system_profiler SPAudioDataType | grep -q "Chorus"; then
    echo "FAIL: Chorus device not visible in system_profiler output"
    echo "Run: log show --predicate 'process == \"coreaudiod\"' --last 2m"
    echo "See FM-001 in 03_FAILURE_MODES.md"
    exit 2
fi
echo "  ok: Chorus device visible"

echo "==> Checking UID via property query..."
UID_OUTPUT=$(swift "$ROOT/Scripts/agent_get_device_uid.swift" "Chorus" 2>&1 || true)
if [ "$UID_OUTPUT" != "ChorusVirtualDevice_v1" ]; then
    echo "FAIL: expected UID 'ChorusVirtualDevice_v1', got '$UID_OUTPUT'"
    exit 3
fi
echo "  ok: UID matches"

echo "==> Checking for coreaudiod faults..."
FAULTS=$(log show --predicate 'process == "coreaudiod" and messageType == fault' \
    --last 2m 2>/dev/null | wc -l | tr -d ' ')
if [ "$FAULTS" -gt 5 ]; then  # 5 = the header lines from `log show`
    echo "FAIL: coreaudiod faults detected in last 2 minutes"
    log show --predicate 'process == "coreaudiod" and messageType == fault' --last 2m
    exit 4
fi
echo "  ok: no faults"

echo
echo "Smoke test PASSED."
exit 0
