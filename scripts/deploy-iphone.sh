#!/usr/bin/env bash
# Build, sign, install and launch InIt on the connected iPhone. Keeps app data (installs over).
# Usage: scripts/deploy-iphone.sh [--skip-tests] [DEVICE_UDID]
# This installs a DEVELOPMENT build (environment development: sample data, Developer Tools) on the owner's own iPhone,
# on purpose. It is never for TestFlight or the App Store: it uses `build`, not `archive`, and a development build that is
# archived refuses to start. Distribution is the InIt-Production scheme.
# Requires Config/Secrets.Development.xcconfig (gitignored) with Supabase URL/anon key and DEVELOPMENT_TEAM.
set -euo pipefail
cd "$(dirname "$0")/.."
SKIP=0; [ "${1:-}" = "--skip-tests" ] && { SKIP=1; shift; }
UDID="${1:-$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && (/available/ || /connected/) {print $3; exit}')}"
[ -n "$UDID" ] || { echo "No available iPhone. Plug in, unlock, trust this Mac." >&2; exit 1; }
BID=com.initapp.ios.dev
DD=build/DerivedData
# Build number = commit count, so every install is monotonically newer (keeps data, allows upgrade).
BUILD=$(git rev-list --count HEAD)
[ "$SKIP" = 1 ] || { echo "== Package tests"; scripts/package-test.sh test; }
xcodegen generate --spec project.yml >/dev/null
echo "== Build $BUILD ($(git rev-parse --short HEAD)) for $UDID"
xcodebuild -project InIt.xcodeproj -scheme InIt-Development -configuration Release-Development \
  -destination "id=$UDID" -derivedDataPath "$DD" -allowProvisioningUpdates \
  CURRENT_PROJECT_VERSION="$BUILD" build | tail -3
APP="$DD/Build/Products/Release-Development-iphoneos/InIt.app"
xcrun devicectl device install app --device "$UDID" "$APP"
xcrun devicectl device process launch --device "$UDID" --terminate-existing "$BID"
echo "Installed build $BUILD"
