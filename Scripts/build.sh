#!/usr/bin/env bash
# Scripts/build.sh
#
# Builds Chorus.app + ChorusAudio.driver with ad-hoc signing. Output in build/.
#
# Chorus is local-dev-only: ad-hoc signing + SIP disabled. See README for
# the one-time SIP step. Nothing in this repo targets distribution — no
# Developer ID, no notarization, no DMG.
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

echo "==> Building Chorus (ad-hoc)..."
xcodebuild \
    -project "$ROOT/Chorus.xcodeproj" \
    -scheme Chorus \
    -configuration Release \
    -derivedDataPath "$DERIVED" \
    -destination 'generic/platform=macOS' \
    CODE_SIGN_IDENTITY="-" \
    CODE_SIGN_STYLE=Manual \
    DEVELOPMENT_TEAM="" \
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

# Belt-and-braces re-sign ad-hoc. xcodebuild already ad-hoc-signed once;
# this just lets us re-attach the app's entitlements consistently.
echo "==> Re-signing ad-hoc"
codesign --force --sign - "$BUILD_DIR/ChorusAudio.driver"
codesign --force --sign - \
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
echo "Next:  sudo ./Scripts/install.sh   (requires SIP disabled — see README)"
