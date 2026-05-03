#!/usr/bin/env bash
# Scripts/install.sh
#
# Copies build/ChorusAudio.driver into /Library/Audio/Plug-Ins/HAL/ and kicks
# coreaudiod. Requires sudo.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
DRIVER_SRC="$ROOT/build/ChorusAudio.driver"
DRIVER_DST="/Library/Audio/Plug-Ins/HAL/ChorusAudio.driver"

if [ ! -d "$DRIVER_SRC" ]; then
    echo "FAIL: $DRIVER_SRC not found. Run Scripts/build.sh first."
    exit 1
fi

echo "==> Installing driver to $DRIVER_DST"
sudo rm -rf "$DRIVER_DST"
sudo cp -R "$DRIVER_SRC" "$DRIVER_DST"
sudo chown -R root:wheel "$DRIVER_DST"
sudo chmod -R 755 "$DRIVER_DST"

echo "==> Kicking coreaudiod so the driver is re-scanned"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod

echo
echo "Installed. Give coreaudiod a second, then run:"
echo "    system_profiler SPAudioDataType | grep -A 5 Chorus"
