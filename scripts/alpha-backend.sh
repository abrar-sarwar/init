#!/usr/bin/env bash
# A LOCAL Supabase backend on this Mac for the internal alpha: your iPhone (same Wi-Fi) talks to it directly.
# Nothing here touches a hosted project. The stack uses the repo's migrations, real GoTrue/PostgREST/storage.
#
#   scripts/alpha-backend.sh start     start (or update) the stack, apply new migrations, print the phone settings
#   scripts/alpha-backend.sh status    show the URL and key the app needs
#   scripts/alpha-backend.sh xcconfig  write Config/Secrets.Development.xcconfig for the phone (gitignored; --force to overwrite)
#   scripts/alpha-backend.sh stop      stop the stack (data is kept)
#   scripts/alpha-backend.sh reset     WIPE the alpha database and re-apply every migration
#
# Environment: INIT_ALPHA_DIR (default ~/innit-alpha-backend), INIT_ALPHA_PORT_BASE (default 62100; ports base..base+9),
# INIT_DEVELOPMENT_TEAM (your Apple team id, written into the xcconfig), INIT_ALPHA_HOST (override the Wi-Fi address).
# Plain HTTP on the home network is accepted by the app in DEVELOPMENT builds only; never expose this stack to the internet.
set -euo pipefail
cd "$(dirname "$0")/.."
REPO="$(pwd)"
DIR="${INIT_ALPHA_DIR:-$HOME/innit-alpha-backend}"
BASE="${INIT_ALPHA_PORT_BASE:-62100}"
API_PORT=$((BASE + 1))
cmd="${1:-status}"

need() { command -v "$1" >/dev/null 2>&1 || { echo "missing: $1 ($2)" >&2; exit 1; }; }
lan_host() {
  if [ -n "${INIT_ALPHA_HOST:-}" ]; then echo "$INIT_ALPHA_HOST"; return; fi
  for i in en0 en1 en2; do ip="$(ipconfig getifaddr "$i" 2>/dev/null || true)"; [ -n "$ip" ] && { echo "$ip"; return; }; done
  echo "no Wi-Fi address found: connect the Mac to Wi-Fi or set INIT_ALPHA_HOST" >&2; exit 1
}
prepare() {
  need docker "install Docker Desktop and start it"; need supabase "brew install supabase/tap/supabase"
  docker info >/dev/null 2>&1 || { echo "Docker is not running" >&2; exit 1; }
  mkdir -p "$DIR/supabase/migrations"
  if [ ! -f "$DIR/supabase/config.jsonc" ] && [ ! -f "$DIR/supabase/config.toml" ]; then
    sed -e "s/__PORT_0__/$((BASE))/g" -e "s/__PORT_1__/$((BASE+1))/g" -e "s/__PORT_2__/$((BASE+2))/g" \
        -e "s/__PORT_3__/$((BASE+3))/g" -e "s/__PORT_4__/$((BASE+4))/g" -e "s/__PORT_7__/$((BASE+7))/g" \
        -e "s/__PORT_8__/$((BASE+8))/g" -e "s/__PORT_9__/$((BASE+9))/g" scripts/alpha-stack/config.jsonc > "$DIR/supabase/config.jsonc"
  fi
  cp -f "$REPO"/supabase/migrations/*.sql "$DIR/supabase/migrations/"
}
env_value() { (cd "$DIR" && supabase status -o env 2>/dev/null) | sed -n "s/^$1=\"\{0,1\}\([^\"]*\)\"\{0,1\}$/\1/p" | head -1; }
running() { (cd "$DIR" && supabase status >/dev/null 2>&1); }

case "$cmd" in
  start)
    prepare
    cd "$DIR"
    if running; then
      supabase migration up
    else
      supabase start -x studio,imgproxy,edge-runtime,logflare,vector,mailpit,postgres-meta
    fi
    echo
    "$REPO/scripts/alpha-backend.sh" status
    ;;
  status)
    [ -d "$DIR/supabase" ] || { echo "not set up yet: run scripts/alpha-backend.sh start" >&2; exit 1; }
    running || { echo "stack is not running: scripts/alpha-backend.sh start" >&2; exit 1; }
    HOST="$(lan_host)"
    KEY="$(env_value PUBLISHABLE_KEY)"; [ -n "$KEY" ] || KEY="$(env_value ANON_KEY)"
    case "$KEY" in sb_secret_*|"") echo "refusing: no publishable key found" >&2; exit 1 ;; esac
    echo "Alpha backend is running."
    echo "  URL (phone, same Wi-Fi): http://$HOST:$API_PORT"
    echo "  URL (simulator/this Mac): http://127.0.0.1:$API_PORT"
    echo "  publishable key: $KEY"
    echo "  next: scripts/alpha-backend.sh xcconfig"
    ;;
  xcconfig)
    OUT="Config/Secrets.Development.xcconfig"
    if [ -e "$OUT" ] && [ "${2:-}" != "--force" ]; then echo "$OUT exists; pass --force to overwrite" >&2; exit 1; fi
    git check-ignore -q "$OUT" || { echo "refusing: $OUT is not gitignored" >&2; exit 1; }
    running || { echo "stack is not running: scripts/alpha-backend.sh start" >&2; exit 1; }
    HOST="$(lan_host)"
    KEY="$(env_value PUBLISHABLE_KEY)"; [ -n "$KEY" ] || KEY="$(env_value ANON_KEY)"
    case "$KEY" in sb_secret_*|"") echo "refusing: no publishable key found" >&2; exit 1 ;; esac
    cat > "$OUT" <<CFG
// Written by scripts/alpha-backend.sh (gitignored). Local alpha backend on this Mac, reached over Wi-Fi.
SUPABASE_URL = http:/\$()/$HOST:$API_PORT
SUPABASE_ANON_KEY = $KEY
SUPABASE_PROFILE_SYNC = YES
SUPABASE_FRIENDS_SYNC = YES
DEVELOPMENT_TEAM = ${INIT_DEVELOPMENT_TEAM:-YOUR_TEAM_ID}
CFG
    echo "wrote $OUT (URL http://$HOST:$API_PORT)."
    [ -n "${INIT_DEVELOPMENT_TEAM:-}" ] || echo "edit DEVELOPMENT_TEAM in it (or rerun with INIT_DEVELOPMENT_TEAM=<team id> --force)."
    echo "then: make generate, and run on the phone as described in docs/ALPHA_INSTALL.md"
    ;;
  stop)
    [ -d "$DIR/supabase" ] || exit 0
    (cd "$DIR" && supabase stop)
    ;;
  reset)
    prepare
    read -r -p "This WIPES the alpha database in $DIR. Type RESET to continue: " ans
    [ "$ans" = "RESET" ] || { echo "cancelled"; exit 1; }
    (cd "$DIR" && supabase db reset)
    ;;
  *) echo "usage: $0 start|status|xcconfig|stop|reset" >&2; exit 2 ;;
esac
