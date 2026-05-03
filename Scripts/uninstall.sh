#!/usr/bin/env bash
# Scripts/uninstall.sh
#
# Removes ChorusAudio.driver from /Library/Audio/Plug-Ins/HAL/ and kicks
# coreaudiod so the virtual device disappears.
#
set -euo pipefail

DRIVER_DST="/Library/Audio/Plug-Ins/HAL/ChorusAudio.driver"

if [ -d "$DRIVER_DST" ]; then
    echo "==> Removing $DRIVER_DST"
    sudo rm -rf "$DRIVER_DST"
else
    echo "==> $DRIVER_DST not present; nothing to remove."
fi

echo "==> Kicking coreaudiod"
sudo launchctl kickstart -kp system/com.apple.audio.coreaudiod

echo
echo "Uninstalled."
