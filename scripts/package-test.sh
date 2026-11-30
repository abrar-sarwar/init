#!/usr/bin/env bash
# Builds and tests Packages/InItKit with whatever Swift toolchain is available.
#
# With Xcode installed this is plain `swift test`. With only the Command Line Tools, the newest
# macOS SDK turns SwiftUI's `@State` into a macro whose plugin ships only inside Xcode, and the
# Swift Testing macro plugin has to be pointed at explicitly. This script works out which
# situation it is in so `make package-test` behaves the same everywhere.
set -euo pipefail

cd "$(dirname "$0")/../Packages/InItKit"

ARGS=()
if ! xcode-select -p 2>/dev/null | grep -q "Xcode.app"; then
  CLT="/Library/Developer/CommandLineTools"
  # Prefer a macOS 26.x SDK (SwiftUI property wrappers are plain types there).
  for sdk in "$CLT"/SDKs/MacOSX26*.sdk; do
    if [ -d "$sdk" ]; then export SDKROOT="$sdk"; fi
  done
  PLUGIN_DIR="$CLT/usr/lib/swift/host/plugins/testing"
  if [ -d "$PLUGIN_DIR" ]; then
    ARGS+=(-Xswiftc -plugin-path -Xswiftc "$PLUGIN_DIR")
  fi
  echo "ℹ️  Xcode not found; using Command Line Tools with SDKROOT=${SDKROOT:-default}"
fi

exec swift "${1:-test}" "${ARGS[@]}" "${@:2}"
