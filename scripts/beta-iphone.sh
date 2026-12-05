#!/usr/bin/env bash
# Friends beta: build, sign, install (or update) InIt on a connected iPhone, keeping the app's data.
#
# usage:
#   scripts/beta-iphone.sh check                 checks only: config, hosted backend, device build compiles (no device)
#   scripts/beta-iphone.sh install [UDID]        build + install over the existing app + launch
#   scripts/beta-iphone.sh version [UDID]        which InIt build is installed on the phone
#   scripts/beta-iphone.sh logs [UDID]           InIt's log lines (celebrations, sync, storage) from the phone
#
# What it guarantees:
#   * the build talks to the hosted Supabase project only (never this Mac, localhost or the LAN), so it keeps working
#     when the Mac is off;
#   * Release-Development configuration: no Developer Tools, no sample data (a backend is configured), AI off;
#   * same bundle id (com.initapp.ios.dev) and team, so installing again UPDATES the app and keeps its data;
#   * build number = commit count, so every install is newer than the last.
# Free Apple account (Personal Team): installs expire after 7 days and need the phone connected to this Mac to renew;
# see docs/FRIENDS_BETA.md section 4. Nothing here purchases or changes any Apple account.
set -euo pipefail
cd "$(dirname "$0")/.."
CMD="${1:-check}"; shift || true
XC=Config/Secrets.Development.xcconfig
BID=com.initapp.ios.dev
DD=build/DerivedData-beta
val() { grep -E "^[[:space:]]*$1[[:space:]]*=" "$XC" | tail -1 | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]+\/\/.*$//; s/[[:space:]]+$//; s/\$\(\)//g'; }
device() {
  local u="${1:-}"
  [ -n "$u" ] || u=$(xcrun devicectl list devices 2>/dev/null | awk '/physical/ && (/available/ || /connected/) {print $3; exit}')
  [ -n "$u" ] || { echo "No iPhone found. Connect it with a cable, unlock it, tap Trust, and turn on Developer Mode." >&2; exit 1; }
  echo "$u"
}

checks() {
  local bad=0
  [ -f "$XC" ] || { echo "FAIL  $XC missing (copy Config/Secrets.example.xcconfig and fill it in)"; exit 1; }
  local url; url=$(val SUPABASE_URL)
  if [[ "$url" =~ ^https://[a-z0-9]+\.supabase\.co/?$ ]]; then echo "PASS  backend is the hosted Supabase project (works with this Mac off)"
  else echo "FAIL  SUPABASE_URL is not https://<ref>.supabase.co (localhost/LAN builds stop working when the Mac is off)"; bad=1; fi
  local key; key=$(val SUPABASE_ANON_KEY)
  if [[ "$key" == sb_secret_* ]] || [[ -z "$key" ]]; then echo "FAIL  SUPABASE_ANON_KEY missing or a secret key"; bad=1; else echo "PASS  publishable key present (value not shown)"; fi
  for k in SUPABASE_GOAL_SYNC SUPABASE_BETA_REPORTS SUPABASE_PROFILE_SYNC SUPABASE_FRIENDS_SYNC; do
    [ "$(val $k)" = "YES" ] && echo "PASS  $k = YES" || { echo "FAIL  $k is not YES"; bad=1; }
  done
  [ "$(val SUPABASE_PHONE_AUTH)" = "YES" ] && { echo "WARN  phone sign-in on: only if an SMS provider is configured"; } || echo "PASS  phone sign-in hidden"
  [ -n "$(val GOOGLE_IOS_CLIENT_ID)" ] && echo "PASS  Google client id present" || { echo "FAIL  Google client id missing"; bad=1; }
  [ -n "$(val DEVELOPMENT_TEAM)" ] && echo "PASS  signing team set" || { echo "FAIL  DEVELOPMENT_TEAM missing"; bad=1; }
  grep -qE '^AI_MODE = off' Config/Shared.xcconfig && ! grep -qE '^AI_MODE' "$XC" && echo "PASS  AI off" || echo "WARN  AI_MODE overridden; the friends beta keeps AI off"
  [ -z "$(git status --porcelain -- Packages App project.yml Config/Shared.xcconfig)" ] && echo "PASS  source tree clean ($(git rev-parse --short HEAD))" || echo "WARN  uncommitted source changes: the build won't match a commit"
  return $bad
}

build() { # $1 = destination
  xcodegen generate --spec project.yml >/dev/null
  xcodebuild -project InIt.xcodeproj -scheme InIt-Development -configuration Release-Development \
    -destination "$1" -derivedDataPath "$DD" -allowProvisioningUpdates \
    CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" "${@:2}" build 2>&1 | grep -E 'error:|BUILD (SUCCEEDED|FAILED)' | sort -u
}

case "$CMD" in
  check)
    checks
    echo "== Device build (Release-Development, arm64, unsigned) to prove it compiles"
    build "generic/platform=iOS" CODE_SIGNING_ALLOWED=NO
    ;;
  install)
    checks
    UDID=$(device "${1:-}")
    echo "== Build $(git rev-list --count HEAD) ($(git rev-parse --short HEAD)) for $UDID"
    build "id=$UDID" | tee /dev/stderr | grep -q 'BUILD SUCCEEDED'
    APP="$DD/Build/Products/Release-Development-iphoneos/InIt.app"
    xcrun devicectl device install app --device "$UDID" "$APP"   # installs over: the app's data is kept
    xcrun devicectl device process launch --device "$UDID" --terminate-existing "$BID"
    "$0" version "$UDID"
    ;;
  version)
    UDID=$(device "${1:-}")
    xcrun devicectl device info apps --device "$UDID" --bundle-id "$BID" 2>/dev/null | grep -iE "$BID|version" || echo "InIt is not installed on $UDID"
    ;;
  logs)
    UDID=$(device "${1:-}")
    OUT="build/device-logs-$(date +%Y%m%d-%H%M).logarchive"
    echo "Collecting the last hour of logs (macOS may ask for your password)..."
    sudo log collect --device-udid "$UDID" --last 1h --output "$OUT"
    log show "$OUT" --predicate 'subsystem == "com.initapp.ios"' --info --style compact | tail -200
    echo "Full archive: $OUT (open in Console.app)"
    ;;
  *) sed -n 2,9p "$0"; exit 2 ;;
esac
