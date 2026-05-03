#!/usr/bin/env bash
# Scripts/build.sh
#
# Builds both targets (Chorus.app and ChorusAudio.driver) via xcodebuild and
# signs each. Output goes to build/.
#
# Signing identity is taken from $DEVELOPER_ID. If unset, falls back to ad-hoc
# ("-"). Ad-hoc is fine for local smoke-compile but coreaudiod will refuse to
# load the driver. Phase 0 DoD requires a real Developer ID; the build still
# succeeds with "-", just prints a loud warning so the developer knows.
#
# Environment:
#   DEVELOPER_ID   "Developer ID Application: Name (TEAM)" or "-" for ad-hoc.
#   TEAM_ID        Required by xcodegen; may be empty for ad-hoc builds.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
DERIVED="$ROOT/build/DerivedData"
DEVELOPER_ID="${DEVELOPER_ID:--}"

if [ "$DEVELOPER_ID" = "-" ]; then
    echo "!! WARNING: ad-hoc signing (DEVELOPER_ID unset)."
    echo "!! The driver will not load in coreaudiod on macOS 14+."
    echo "!! Set DEVELOPER_ID=\"Developer ID Application: ... (TEAMID)\" for a real build."
    echo
fi

mkdir -p "$BUILD_DIR"

if [ ! -d "$ROOT/Chorus.xcodeproj" ]; then
    echo "==> Chorus.xcodeproj missing, running xcodegen..."
    (cd "$ROOT" && xcodegen generate)
fi

echo "==> Building Chorus scheme (app + driver)..."
xcodebuild \
    -project "$ROOT/Chorus.xcodeproj" \
    -scheme Chorus \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=macOS' \
    CODE_SIGN_IDENTITY="$DEVELOPER_ID" \
    CODE_SIGN_STYLE=Manual \
    OTHER_CODE_SIGN_FLAGS="--timestamp" \
    build \
    | tail -40

APP_SRC="$DERIVED/Build/Products/Release/Chorus.app"
DRV_BUILT=""
for candidate in \
    "$DERIVED/Build/Products/Release/ChorusAudio.driver" \
    "$DERIVED/Build/Products/Release/ChorusAudio.bundle" \
    "$DERIVED/Build/Products/Release/ChorusAudioDriver.driver" \
    "$DERIVED/Build/Products/Release/ChorusAudioDriver.bundle"; do
    if [ -d "$candidate" ]; then DRV_BUILT="$candidate"; break; fi
done
if [ -z "$DRV_BUILT" ]; then
    echo "FAIL: driver bundle not found under $DERIVED/Build/Products/Release"
    ls "$DERIVED/Build/Products/Release" || true
    exit 2
fi

echo "==> Copying artefacts into $BUILD_DIR"
rm -rf "$BUILD_DIR/Chorus.app" "$BUILD_DIR/ChorusAudio.driver"
cp -R "$APP_SRC" "$BUILD_DIR/Chorus.app"
cp -R "$DRV_BUILT" "$BUILD_DIR/ChorusAudio.driver"

echo "==> Re-signing artefacts with identity: $DEVELOPER_ID"
codesign --force --sign "$DEVELOPER_ID" --timestamp --options=runtime \
    "$BUILD_DIR/ChorusAudio.driver"
codesign --force --sign "$DEVELOPER_ID" --timestamp --options=runtime \
    --entitlements "$ROOT/Chorus/Chorus.entitlements" \
    "$BUILD_DIR/Chorus.app"

echo "==> Verifying signatures"
codesign --verify --verbose=2 "$BUILD_DIR/Chorus.app"
codesign --verify --verbose=2 "$BUILD_DIR/ChorusAudio.driver"

echo
echo "Build complete."
echo "  app:    $BUILD_DIR/Chorus.app"
echo "  driver: $BUILD_DIR/ChorusAudio.driver"
