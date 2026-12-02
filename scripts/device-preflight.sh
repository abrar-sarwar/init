#!/usr/bin/env bash
# Read-only checks before installing InIt on a physical iPhone. Makes no network calls, changes nothing,
# and never prints secret values (only whether a value is present and not a placeholder).
# Usage: scripts/device-preflight.sh [path/to/Secrets.Development.xcconfig]
# Exit status: 0 when nothing FAILed (WARN is allowed), 1 otherwise. See docs/DEVICE_INSTALL.md.
set -uo pipefail
cd "$(dirname "$0")/.."

SECRETS="${1:-Config/Secrets.Development.xcconfig}"
fails=0
warns=0
pass() { printf 'PASS  %s\n' "$1"; }
warn() { printf 'WARN  %s\n' "$1"; warns=$((warns + 1)); }
fail() { printf 'FAIL  %s\n' "$1"; fails=$((fails + 1)); }

# Value of KEY in the secrets file (last assignment wins; trailing // comments and spaces removed).
value_of() {
  [ -f "$SECRETS" ] || return 0
  grep -E "^[[:space:]]*$1[[:space:]]*=" "$SECRETS" | tail -1 | sed -E 's/^[^=]*=[[:space:]]*//; s/[[:space:]]+\/\/.*$//; s/[[:space:]]+$//'
}

# 1. Xcode
xcode_version=""
if command -v xcodebuild >/dev/null 2>&1; then
  xcode_version=$(xcodebuild -version 2>/dev/null | sed -n 1p)
fi
if [ -n "$xcode_version" ]; then
  major=$(printf '%s' "$xcode_version" | sed -E 's/[^0-9]*([0-9]+).*/\1/')
  if [ "${major:-0}" -ge 16 ]; then pass "$xcode_version (16+ required for the iOS 18 SDK)"; else fail "$xcode_version is older than Xcode 16"; fi
else
  fail "xcodebuild not usable: install Xcode and run 'sudo xcode-select -s /Applications/Xcode.app' (owner action)"
fi

# 2. XcodeGen
if command -v xcodegen >/dev/null 2>&1; then pass "xcodegen $(xcodegen --version 2>/dev/null | awk '{print $NF}')"; else fail "xcodegen missing: brew install xcodegen"; fi

# 3. Secrets file and placeholders
if [ ! -f "$SECRETS" ]; then
  fail "$SECRETS missing: cp Config/Secrets.example.xcconfig $SECRETS and fill it in"
else
  if git check-ignore -q "$SECRETS" 2>/dev/null; then pass "$SECRETS exists and is gitignored"; else fail "$SECRETS is NOT gitignored: do not commit it"; fi

  url=$(value_of SUPABASE_URL)
  case "$url" in
    "") warn "SUPABASE_URL empty: a Release build refuses to start without a backend" ;;
    *YOUR-PROJECT-REF*) fail "SUPABASE_URL is still the placeholder" ;;
    *) pass "SUPABASE_URL set (value not shown)" ;;
  esac

  key=$(value_of SUPABASE_ANON_KEY)
  case "$key" in
    "") warn "SUPABASE_ANON_KEY empty: a Release build refuses to start without a backend" ;;
    *REPLACE_ME*) fail "SUPABASE_ANON_KEY is still the placeholder" ;;
    sb_secret_* | *service_role*) fail "SUPABASE_ANON_KEY looks like a privileged key: remove it now, use the publishable/anon key only" ;;
    *) pass "SUPABASE_ANON_KEY set and not secret-shaped (value not shown)" ;;
  esac

  team=$(value_of DEVELOPMENT_TEAM)
  case "$team" in
    "") fail "DEVELOPMENT_TEAM empty: automatic signing needs your 10-character team id" ;;
    ABCDE12345) fail "DEVELOPMENT_TEAM is still the example value" ;;
    *) if printf '%s' "$team" | grep -Eq '^[A-Z0-9]{10}$'; then pass "DEVELOPMENT_TEAM set (10 characters)"; else warn "DEVELOPMENT_TEAM is not 10 upper-case letters/digits"; fi ;;
  esac

  gid=$(value_of GOOGLE_IOS_CLIENT_ID)
  rev=$(value_of GOOGLE_REVERSED_CLIENT_ID)
  if [ -z "$gid" ]; then
    warn "GOOGLE_IOS_CLIENT_ID empty: the Google button will say it is not set up (email still works)"
  elif printf '%s' "$gid" | grep -q '^1234567890-'; then
    fail "GOOGLE_IOS_CLIENT_ID is still the example value"
  elif [ -z "$rev" ] || printf '%s' "$rev" | grep -q 'unconfigured\|1234567890'; then
    fail "GOOGLE_REVERSED_CLIENT_ID missing or example: Google would not be able to return to the app"
  else
    expected="com.googleusercontent.apps.${gid%.apps.googleusercontent.com}"
    if [ "$rev" = "$expected" ]; then pass "Google iOS client id and reversed scheme agree"; else fail "GOOGLE_REVERSED_CLIENT_ID does not match GOOGLE_IOS_CLIENT_ID reversed"; fi
  fi
  [ -z "$(value_of GOOGLE_WEB_CLIENT_ID)" ] && warn "GOOGLE_WEB_CLIENT_ID empty (server client id; only needed if Supabase checks the web audience)"

  # Sync flags only make sense once the migrations are applied; remind, do not judge.
  [ "$(value_of SUPABASE_PROFILE_SYNC)" = "YES" ] || warn "SUPABASE_PROFILE_SYNC is not YES: profiles stay on the phone (set YES only after migration 0005 is applied)"
fi

# 4. Secret-shaped strings in tracked files (names only)
if git grep -Iq -E 'sb_secret_[A-Za-z0-9]{10,}|-----BEGIN [A-Z ]*PRIVATE KEY|GOCSPX-[A-Za-z0-9_-]{10,}' -- . ':!*.md' ':!Packages/InItKit/Tests' ':!.swiftlint.yml' 2>/dev/null; then
  fail "a tracked file contains a secret-shaped string: run git grep to find it"
else
  pass "no secret-shaped strings in tracked files (pattern check, not a guarantee)"
fi

# 5. Connected device
device_line=""
if xcrun devicectl --help >/dev/null 2>&1; then
  device_line=$(xcrun devicectl list devices 2>/dev/null | awk '/iPhone|physical/ && (/available|connected/) {print; exit}')
  if [ -n "$device_line" ]; then
    pass "an iPhone is available to devicectl (name and identifier not printed)"
  else
    fail "no available iPhone: connect by cable, unlock, tap Trust, and enable Developer Mode"
  fi
elif xcrun xctrace list devices >/dev/null 2>&1; then
  if xcrun xctrace list devices 2>/dev/null | sed '/Simulators/,$d' | grep -E 'iPhone' | grep -vq 'Mac'; then
    pass "an iPhone is listed by xctrace"
  else
    fail "no iPhone listed by xctrace"
  fi
else
  warn "neither devicectl nor xctrace is available; cannot check for a device"
fi

# 6. Developer Mode: only a hint, because the state is read from the phone and may need it to be unlocked.
warn "Developer Mode cannot be confirmed from here: on the iPhone, Settings > Privacy & Security > Developer Mode must be On (restart required)"

echo
if [ "$fails" -eq 0 ]; then
  echo "Result: PASS ($warns warning(s))"
  exit 0
fi
echo "Result: FAIL ($fails failure(s), $warns warning(s))"
exit 1
