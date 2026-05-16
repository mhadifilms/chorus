#!/usr/bin/env bash
# Scripts/build.sh
#
# Builds Chorus.app + ChorusAudio.driver with Apple Development signing.
# Output in build/.
#
# Chorus is local-dev-only: development certificate, no Developer ID,
# no notarization, no DMG.
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD_DIR="$ROOT/build"
DERIVED="$ROOT/build/DerivedData"

mkdir -p "$BUILD_DIR"

if [ ! -d "$ROOT/Chorus.xcodeproj" ]; then
    echo "==> Chorus.xcodeproj missing, running xcodegen..."
    (cd "$ROOT" && xcodegen generate)
fi

TEAM_ID="${DEVELOPMENT_TEAM:-}"
SIGN_IDENTITY="${CODE_SIGN_IDENTITY:-Apple Development}"

if [ -z "$TEAM_ID" ]; then
    echo "FAIL: set DEVELOPMENT_TEAM to your Apple Developer team ID." >&2
    echo "Example: DEVELOPMENT_TEAM=XXXXXXXXXX ./Scripts/build.sh" >&2
    exit 1
fi

echo "==> Building Chorus with $SIGN_IDENTITY"
xcodebuild \
    -project "$ROOT/Chorus.xcodeproj" \
    -scheme Chorus \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=macOS' \
    CODE_SIGN_IDENTITY="$SIGN_IDENTITY" \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM="$TEAM_ID" \
    build \
    | tail -30

APP_SRC="$DERIVED/Build/Products/Release/Chorus.app"
DRV_BUILT=""
for candidate in \
    "$DERIVED/Build/Products/Release/ChorusAudio.driver" \
    "$DERIVED/Build/Products/Release/ChorusAudioDriver.driver"; do
    if [ -d "$candidate" ]; then DRV_BUILT="$candidate"; break; fi
done
if [ -z "$DRV_BUILT" ]; then
    echo "FAIL: driver bundle not found under $DERIVED/Build/Products/Release" >&2
    ls "$DERIVED/Build/Products/Release" || true
    exit 2
fi

echo "==> Copying artefacts into $BUILD_DIR"
rm -rf "$BUILD_DIR/Chorus.app" "$BUILD_DIR/ChorusAudio.driver"
cp -R "$APP_SRC" "$BUILD_DIR/Chorus.app"
cp -R "$DRV_BUILT" "$BUILD_DIR/ChorusAudio.driver"

# Belt-and-braces re-sign. xcodebuild already signed once;
# this just lets us re-attach the app's entitlements consistently.
echo "==> Re-signing with $SIGN_IDENTITY"
codesign --force --sign "$SIGN_IDENTITY" "$BUILD_DIR/ChorusAudio.driver"
codesign --force --sign "$SIGN_IDENTITY" \
    --entitlements "$ROOT/Chorus/Chorus.entitlements" \
    "$BUILD_DIR/Chorus.app"

echo "==> Verifying signatures"
codesign --verify --verbose=2 "$BUILD_DIR/Chorus.app"
codesign --verify --verbose=2 "$BUILD_DIR/ChorusAudio.driver"

echo
echo "Build complete."
echo "  app:    $BUILD_DIR/Chorus.app"
echo "  driver: $BUILD_DIR/ChorusAudio.driver"
echo
echo "Next:  sudo ./Scripts/install.sh"
