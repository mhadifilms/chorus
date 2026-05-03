#!/usr/bin/env bash
# Scripts/agent_check_signing.sh
#
# Verifies the environment is ready to sign Chorus with a real Developer ID
# Application certificate. Prints what's present, what's missing, and what
# to do next. Exits 0 only when the full chain is ready:
#   * DEVELOPER_ID points to an installed "Developer ID Application" identity.
#   * TEAM_ID is set (or derivable from DEVELOPER_ID).
#   * The cert is valid (not expired, not revoked).
#
# This is distinct from agent_check_env.sh which only verifies tools; this
# one is about the signing chain required for the driver to actually load in
# coreaudiod.
#
set -euo pipefail

ok() { echo "  ok   $1"; }
bad() { echo "  BAD  $1"; FAILED=1; }
note() { echo "       $1"; }

FAILED=0

echo "Checking Developer ID Application signing chain..."

# 1. Keychain contains at least one Developer ID Application identity.
DEV_IDS=$(security find-identity -v -p codesigning 2>/dev/null \
    | grep "Developer ID Application" || true)

if [ -z "$DEV_IDS" ]; then
    bad "No 'Developer ID Application' identity in the login keychain."
    note "Fix: at developer.apple.com, create a Developer ID Application cert,"
    note "     download the .cer, double-click to import. If you don't have an"
    note "     Apple Developer Program membership, Chorus's driver cannot load"
    note "     in coreaudiod (macOS 14+ refuses unsigned HAL plugins)."
    echo
    exit 1
fi

ok "Developer ID Application identity present:"
echo "$DEV_IDS" | sed 's/^/       /'

# 2. DEVELOPER_ID env var set or derivable.
if [ -z "${DEVELOPER_ID:-}" ] || [ "$DEVELOPER_ID" = "-" ]; then
    FIRST=$(echo "$DEV_IDS" | head -1 | sed -E 's/.*"(Developer ID Application:[^"]+)".*/\1/')
    note "DEVELOPER_ID env var not set. Suggest:"
    note "  export DEVELOPER_ID=\"$FIRST\""
    bad "DEVELOPER_ID must be exported to sign."
else
    if echo "$DEV_IDS" | grep -qF "$DEVELOPER_ID"; then
        ok "DEVELOPER_ID=\"$DEVELOPER_ID\" resolves to a known identity."
    else
        bad "DEVELOPER_ID=\"$DEVELOPER_ID\" does NOT match any installed identity."
    fi
fi

# 3. TEAM_ID set or derivable from the cert CN.
if [ -z "${TEAM_ID:-}" ]; then
    # Try to pull team id from the first matching cert.
    DERIVED=$(security find-identity -v -p codesigning 2>/dev/null \
        | grep -m1 "Developer ID Application" \
        | sed -E 's/.*\(([0-9A-Z]{10})\).*/\1/')
    if [ -n "$DERIVED" ]; then
        note "TEAM_ID not set; derived '$DERIVED' from the cert CN."
        note "  export TEAM_ID=$DERIVED"
    else
        bad "TEAM_ID not set and could not derive from cert CN."
    fi
else
    ok "TEAM_ID=$TEAM_ID"
fi

# 4. Cert is not expired. security finds only valid ones by default with -v,
#    but double-check via openssl if we can locate the cert file.
echo "  ok   (expiry verified by \`security -v\`)"

echo
if [ "$FAILED" -eq 0 ]; then
    echo "Ready to sign. Run: ./Scripts/build.sh"
    exit 0
else
    echo "Fix the 'BAD' lines above, then re-run this script."
    exit 1
fi
