#!/usr/bin/env bash
# Scripts/agent_check_env.sh
#
# Verifies the build environment has everything the agent needs.
# Exits 0 if all good, non-zero with the missing tool name otherwise.
#
set -e

ok() { echo "  ok   $1"; }
miss() { echo "  MISS $1"; MISSING+=("$1"); }

MISSING=()

echo "Checking build environment..."

# Xcode
if xcodebuild -version >/dev/null 2>&1; then
    ok "xcodebuild ($(xcodebuild -version | head -1))"
else
    miss "Xcode (install from App Store, then run sudo xcode-select -s /Applications/Xcode.app)"
fi

# clang++
if clang++ --version >/dev/null 2>&1; then
    ok "clang++"
else
    miss "clang++ (should come with Xcode CLI tools)"
fi

# xcodegen
if xcodegen --version >/dev/null 2>&1; then
    ok "xcodegen ($(xcodegen --version 2>&1 | head -1))"
else
    miss "xcodegen (brew install xcodegen)"
fi

# swiftformat
if swiftformat --version >/dev/null 2>&1; then
    ok "swiftformat ($(swiftformat --version))"
else
    miss "swiftformat (brew install swiftformat)"
fi

# clang-format
if clang-format --version >/dev/null 2>&1; then
    ok "clang-format"
else
    miss "clang-format (brew install clang-format)"
fi

# SIP status — the driver (ad-hoc signed) only loads with SIP disabled.
SIP_STATUS=$(csrutil status 2>/dev/null | head -1)
case "$SIP_STATUS" in
    *disabled*) ok "SIP disabled (driver can load)" ;;
    *enabled*)  miss "SIP is enabled — disable via Recovery + \`csrutil disable\` (see README). App tests still pass either way." ;;
    *)          miss "Could not read SIP status (\`csrutil status\` failed)." ;;
esac

# uuidgen (for factory UUIDs)
if command -v uuidgen >/dev/null 2>&1; then
    ok "uuidgen"
else
    miss "uuidgen"
fi

if [ "${#MISSING[@]}" -eq 0 ]; then
    echo
    echo "Environment OK."
    exit 0
else
    echo
    echo "Missing tools:"
    for m in "${MISSING[@]}"; do echo "  - $m"; done
    exit 1
fi
