#!/usr/bin/env bash
# Scripts/notarize.sh
#
# Build the release DMG, submit it for notarization via notarytool, and
# staple the ticket.
#
# Prereqs:
#   * A notarytool credential profile stored in the keychain:
#       xcrun notarytool store-credentials Chorus-profile \
#           --apple-id you@example.com \
#           --team-id XXXXXXXXXX \
#           --password <app-specific-password>
#   * Valid Developer ID Application cert loaded.
#   * DEVELOPER_ID env var set (same convention as build.sh).
#
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
PROFILE="${NOTARY_PROFILE:-Chorus-profile}"
DMG="$ROOT/build/Chorus.dmg"

if [ -z "${DEVELOPER_ID:-}" ] || [ "$DEVELOPER_ID" = "-" ]; then
    echo "FAIL: DEVELOPER_ID must be set to a real Developer ID Application identity."
    exit 1
fi

echo "==> Running build.sh"
DEVELOPER_ID="$DEVELOPER_ID" "$ROOT/Scripts/build.sh"

echo "==> Assembling DMG"
"$ROOT/Scripts/make_dmg.sh"

if [ ! -f "$DMG" ]; then
    echo "FAIL: DMG not produced at $DMG"
    exit 2
fi

echo "==> Submitting for notarization"
xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait

echo "==> Stapling ticket"
xcrun stapler staple "$DMG"

echo
echo "Notarized DMG at: $DMG"
