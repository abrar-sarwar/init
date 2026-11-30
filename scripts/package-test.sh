#!/usr/bin/env bash
# Builds and tests Packages/InItKit with whatever Swift toolchain is available.
#
# Preference order:
#   1. Xcode, when DEVELOPER_DIR points at one or `xcode-select -p` does: plain `swift test`.
#   2. Xcode.app present in /Applications but not selected (switching needs sudo): use it via
#      DEVELOPER_DIR, still plain `swift test`.
#   3. Command Line Tools only: the newest macOS SDK turns SwiftUI's `@State` into a macro whose
#      plugin ships only inside Xcode, and the Swift Testing macro plugin must be pointed at
#      explicitly, so pin a macOS 26.x SDK and pass the plugin path.
set -euo pipefail

cd "$(dirname "$0")/../Packages/InItKit"

ARGS=()
if [ -n "${DEVELOPER_DIR:-}" ] && [ -x "${DEVELOPER_DIR}/usr/bin/xcodebuild" ]; then
  echo "ℹ️  Using Xcode at ${DEVELOPER_DIR}"
elif xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
  : # Xcode is the selected developer directory; nothing to do.
elif [ -x /Applications/Xcode.app/Contents/Developer/usr/bin/xcodebuild ]; then
  export DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer
  echo "ℹ️  Xcode not selected (run: sudo xcode-select -s /Applications/Xcode.app); using DEVELOPER_DIR=${DEVELOPER_DIR}"
else
  CLT="/Library/Developer/CommandLineTools"
  for sdk in "$CLT"/SDKs/MacOSX26*.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; fi
  done
  PLUGIN_DIR="$CLT/usr/lib/swift/host/plugins/testing"
  if [ -d "$PLUGIN_DIR" ]; then
    ARGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR")
  fi
  echo "ℹ️  Xcode not found; using Command Line Tools with SDKROOT=${SDKROOT:-default}"
fi

exec swift "${1:-test}" ${ARGS[@]+"${ARGS[@]}"} "${@:2}"
