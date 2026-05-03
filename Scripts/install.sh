#!/usr/bin/env bash
# Scripts/install.sh
#
# Copies build/ChorusAudio.driver into /Library/Audio/Plug-Ins/HAL/, kicks
# coreaudiod, and verifies the driver actually loaded.
#
# Chorus is ad-hoc signed for local dev. macOS AMFI refuses ad-hoc HAL
# plugins when SIP is enabled on Apple Silicon, so this install will fail
# to surface the device unless SIP is disabled. The README has the SIP
# step — it's a one-time Recovery-mode reboot.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER_SRC="$ROOT/build/ChorusAudio.driver"
DRIVER_DST="/Library/Audio/Plug-Ins/HAL/ChorusAudio.driver"

if [ ! -d "$DRIVER_SRC" ]; then
    echo "FAIL: $DRIVER_SRC not found. Run Scripts/build.sh first." >&2
    exit 1
fi

echo "==> Installing to $DRIVER_DST"
sudo rm -rf "$DRIVER_DST"
sudo cp -R "$DRIVER_SRC" "$DRIVER_DST"
sudo chown -R root:wheel "$DRIVER_DST"
sudo chmod -R 755 "$DRIVER_DST"
sudo xattr -dr com.apple.quarantine "$DRIVER_DST" 2>/dev/null || true

echo "==> Kicking coreaudiod"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod

echo "==> Waiting up to 5 s for the driver to appear..."
loaded="no"
for _ in 1 2 3 4 5 6 7 8 9 10; do
    sleep 0.5
    if system_profiler SPAudioDataType 2>/dev/null \
        | grep -q "Chorus Virtual Audio\|ChorusAudio\|so\.sync\.Chorus"; then
        loaded="yes"
        break
    fi
done

echo
if [ "$loaded" = "yes" ]; then
    echo "Installed and loaded."
    echo "    see it:   system_profiler SPAudioDataType | grep -A 5 Chorus"
    echo "    launch:   open build/Chorus.app"
    exit 0
fi

cat <<'EOF'
Installed, but coreaudiod didn't publish the driver.

Almost always this is AMFI refusing an ad-hoc bundle. Check SIP:

    csrutil status

If SIP is enabled, disable it (one-time, dev-only):
  1. Reboot to Recovery (Apple Silicon: hold Power until "Options" appears).
  2. Utilities → Terminal → run: csrutil disable
  3. Reboot normally.
  4. sudo ./Scripts/install.sh

Actual error from the kernel, if you want to confirm:

    log show --predicate 'subsystem == "com.apple.coreaudio" \
        || process == "coreaudiod" || process == "amfid"' --last 1m \
        | grep -iE "chorus|amfi|reject|denied"

EOF
exit 3
