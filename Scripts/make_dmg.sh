#!/usr/bin/env bash
# Scripts/make_dmg.sh
#
# Packages build/Chorus.app and build/ChorusAudio.driver into a distributable
# DMG. Uses hdiutil only (zero third-party deps).
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
STAGE_DIR="$BUILD_DIR/dmg-stage"
DMG="$BUILD_DIR/Chorus.dmg"
VOL_NAME="Chorus"

for artefact in Chorus.app ChorusAudio.driver; do
    if [ ! -d "$BUILD_DIR/$artefact" ]; then
        echo "FAIL: $BUILD_DIR/$artefact missing. Run Scripts/build.sh first."
        exit 1
    fi
done

rm -rf "$STAGE_DIR" "$DMG"
mkdir -p "$STAGE_DIR"
cp -R "$BUILD_DIR/Chorus.app" "$STAGE_DIR/"
cp -R "$BUILD_DIR/ChorusAudio.driver" "$STAGE_DIR/"
ln -s /Library/Audio/Plug-Ins/HAL "$STAGE_DIR/HAL (drop ChorusAudio.driver here)"
ln -s /Applications "$STAGE_DIR/Applications"

echo "==> Building DMG at $DMG"
hdiutil create -volname "$VOL_NAME" \
    -srcfolder "$STAGE_DIR" \
    -ov -format UDZO \
    "$DMG"

rm -rf "$STAGE_DIR"
echo "Done: $DMG"
