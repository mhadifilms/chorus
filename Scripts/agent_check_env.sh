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

# Developer ID cert
DEV_ID_COUNT=$(security find-identity -v -p codesigning 2>/dev/null \
    | grep -c "Developer ID Application" || true)
if [ "$DEV_ID_COUNT" -ge 1 ]; then
    ok "Developer ID Application cert ($DEV_ID_COUNT found)"
else
    miss "Developer ID Application certificate (request from developer.apple.com)"
fi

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
