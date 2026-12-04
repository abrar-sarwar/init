#!/usr/bin/env bash
# A private development backend for trying the real Milo AI on your own iPhone: a SEPARATE local Supabase stack
# ("initai-dev", ports 564xx) with this branch's migrations and the ai-gateway Edge Function calling Cloudflare
# Workers AI (gpt-oss-20b). Nothing is deployed; no hosted project is touched; the provider token never leaves this
# Mac (it is read from the gitignored supabase/functions/.env and passed only to the local function runtime).
# Synthetic accounts only: do not use it with real personal information.
#
# Usage: scripts/ai-dev-backend.sh <command>
#   up [N]       start the stack (if needed) and the gateway; N = AI requests per person per day (default 40)
#   xcconfig     write Config/Secrets.Development.xcconfig for this backend (refuses to overwrite an existing one)
#   status       what is running, the address the iPhone uses, today's usage
#   limit N      restart the gateway with N requests per person per day (try 2 to see the daily limit)
#   off | on     global kill switch: restart the gateway with AI_ENABLED=false / true
#   pause        stop only the gateway (the app sees the AI as unavailable; try it to see network failure)
#   resume       start the gateway again with the last settings
#   allow EMAIL  put a (synthetic) account on the AI tester allowlist (migration 0044); "allow --list" shows it
#   deny EMAIL   take it off again
#   allowlist on|off   require the allowlist (default on) or let every signed-in account use AI (e2e scripts)
#   emergency on|off   the database pause: every AI request refused at once, no gateway restart (0044)
#   down         stop everything and delete the stack's data and the gateway key
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
HOME_DIR="${INIT_AI_DEV_HOME:-$HOME/.init-ai-dev}"
STACK="$HOME_DIR/stack"
PROJECT=initai-dev
API_PORT=56421
DB_CONTAINER="supabase_db_$PROJECT"
# The Cloudflare credentials file. Another worktree can point at the one it already has (INIT_AI_SECRETS=...).
SECRETS_SRC="${INIT_AI_SECRETS:-$REPO/supabase/functions/.env}"
ENV_FILE="$HOME_DIR/gateway.env"
SETTINGS="$HOME_DIR/settings"
PID_FILE="$HOME_DIR/serve.pid"
LOG="$HOME_DIR/serve.log"

die() { echo "error: $*" >&2; exit 1; }
lan_ip() { ipconfig getifaddr en0 2>/dev/null || ipconfig getifaddr en1 2>/dev/null || echo ""; }
anon_key() { (cd "$STACK" && supabase status -o json 2>/dev/null) | python3 -c 'import json,sys; print(json.load(sys.stdin)["ANON_KEY"])'; }
psql_db() { docker exec -i "$DB_CONTAINER" psql -U postgres -d postgres -v ON_ERROR_STOP=1 -q "$@"; }
running() { docker ps --format '{{.Names}}' | grep -qx "$DB_CONTAINER"; }

ensure_stack() {
  mkdir -p "$HOME_DIR" && chmod 700 "$HOME_DIR"
  if [ ! -f "$STACK/supabase/config.jsonc" ]; then
    mkdir -p "$STACK" && (cd "$STACK" && supabase init >/dev/null)
    python3 - "$STACK/supabase/config.jsonc" "$PROJECT" <<'EOF'
import re, sys
path, project = sys.argv[1], sys.argv[2]
s = open(path).read()
s = re.sub(r'"project_id": "[^"]*"', f'"project_id": "{project}"', s, count=1)
for old, new in {"54321": "56421", "54322": "56422", "54320": "56420", "54329": "56429", "54323": "56423",
                 "54324": "56424", "54327": "56427", "8083": "56483"}.items():
    s = s.replace(f'port": {old},', f'port": {new},')
# Only what the app needs: no Studio, mail catcher, realtime or log pipeline listening on the network.
for section in ["realtime", "studio", "local_smtp", "vector"]:
    s = re.sub(r'("%s": \{[^{}]*?"enabled": )true' % section, r'\1false', s, count=1, flags=re.S)
open(path, "w").write(s)
EOF
  fi
  # Always this branch's current schema and function.
  rm -rf "$STACK/supabase/migrations" "$STACK/supabase/functions"
  cp -R "$REPO/supabase/migrations" "$REPO/supabase/functions" "$STACK/supabase/"
  rm -f "$STACK/supabase/functions/.env"
  if ! running; then
    echo "== Starting the separate stack $PROJECT (first run downloads images and applies all migrations)"
    (cd "$STACK" && supabase start >/dev/null)
  else
    # Already running: apply only migrations this stack hasn't seen (never a reset).
    (cd "$STACK" && supabase migration up --local >/dev/null) || die "a new migration failed on the dev stack"
  fi
}

write_env() {
  local enabled="$1" requests="$2"
  [ -f "$SECRETS_SRC" ] || die "missing $SECRETS_SRC (CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_API_TOKEN)"
  local key
  if [ -f "$HOME_DIR/gateway.key" ]; then key="$(cat "$HOME_DIR/gateway.key")"; else
    key="$(openssl rand -hex 32)"; (umask 077 && printf %s "$key" > "$HOME_DIR/gateway.key")
  fi
  local hash; hash="$(printf %s "$key" | shasum -a 256 | cut -d' ' -f1)"
  psql_db -c "insert into init_ai.gateway_key (id, key_hash) values (true, '$hash') on conflict (id) do update set key_hash = excluded.key_hash" >/dev/null
  (
    umask 077
    {
      grep -E '^(CLOUDFLARE_ACCOUNT_ID|CLOUDFLARE_API_TOKEN)=' "$SECRETS_SRC"
      echo "AI_ENABLED=$enabled"
      echo "AI_PROVIDER=cloudflare"
      echo "AI_MODEL=@cf/openai/gpt-oss-20b"
      echo "AI_FREE_TIER_ONLY=true"
      echo "AI_USER_DAILY_REQUESTS=$requests"
      echo "AI_GATEWAY_KEY=$key"
    } > "$ENV_FILE"
  )
  printf 'ENABLED=%s\nREQUESTS=%s\n' "$enabled" "$requests" > "$SETTINGS"
}

stop_gateway() {
  if [ -f "$PID_FILE" ]; then kill "$(cat "$PID_FILE")" 2>/dev/null || true; rm -f "$PID_FILE"; fi
  pkill -f "supabase functions serve ai-gateway --env-file $ENV_FILE" 2>/dev/null || true
  docker ps --format '{{.Names}}' | grep -E "^supabase_edge_runtime_$PROJECT$" | xargs -r docker stop >/dev/null 2>&1 || true
}

start_gateway() {
  stop_gateway
  # Detached completely (no shared stdin/stdout), so this script returns while the gateway keeps serving.
  pushd "$STACK" >/dev/null
  nohup supabase functions serve ai-gateway --env-file "$ENV_FILE" > "$LOG" 2>&1 < /dev/null &
  echo $! > "$PID_FILE"
  popd >/dev/null
  for _ in $(seq 1 60); do grep -q "Serving functions" "$LOG" 2>/dev/null && break; sleep 2; done
  grep -q "Serving functions" "$LOG" || die "the gateway did not start; see $LOG"
}

settings() { [ -f "$SETTINGS" ] && . "$SETTINGS"; ENABLED="${ENABLED:-true}"; REQUESTS="${REQUESTS:-40}"; }

case "${1:-}" in
  up)
    ensure_stack; settings; write_env true "${2:-$REQUESTS}"; start_gateway
    echo "== Ready. iPhone address: http://$(lan_ip):$API_PORT  (same Wi-Fi as this Mac)"
    echo "   Next: scripts/ai-dev-backend.sh xcconfig, then scripts/deploy-iphone.sh --skip-tests" ;;
  xcconfig)
    running || die "start it first: scripts/ai-dev-backend.sh up"
    out="$REPO/Config/Secrets.Development.xcconfig"
    [ -e "$out" ] && die "$out exists; not overwriting. Set SUPABASE_URL = http:/\$()/$(lan_ip):$API_PORT, SUPABASE_ANON_KEY (scripts/ai-dev-backend.sh status) and AI_MODE = gateway by hand."
    ip="$(lan_ip)"; [ -n "$ip" ] || die "no Wi-Fi address found"
    team="$(grep -hE '^DEVELOPMENT_TEAM *=' "$HOME/dev/init/Config/Secrets.Development.xcconfig" 2>/dev/null | head -1 || true)"
    (
      umask 077
      {
        echo "// Local AI development backend (scripts/ai-dev-backend.sh). Gitignored. The anon key is the LOCAL stack's."
        echo "SUPABASE_URL = http:/\$()/$ip:$API_PORT"
        echo "SUPABASE_ANON_KEY = $(anon_key)"
        echo "AI_MODE = gateway"
        echo "AI_DEV_TOOLS = YES"
        echo "${team:-DEVELOPMENT_TEAM = SET_YOUR_TEAM_ID}"
      } > "$out"
    )
    echo "Wrote $out (SUPABASE_URL http://$ip:$API_PORT, AI_MODE gateway${team:+, DEVELOPMENT_TEAM copied from ~/dev/init})" ;;
  status)
    running || { echo "stopped"; exit 0; }
    settings
    gw=stopped; [ -f "$PID_FILE" ] && kill -0 "$(cat "$PID_FILE")" 2>/dev/null && gw=running
    echo "stack: running ($PROJECT)   gateway: $gw   AI_ENABLED=$ENABLED   per-person daily requests=$REQUESTS"
    echo "iPhone address: http://$(lan_ip):$API_PORT   anon key: $(anon_key)"
    psql_db -Atc "select 'today: ' || coalesce(sum(requests),0) || ' requests, ' || round(coalesce(sum(cost_micros),0)/1e6, 4) || ' USD equivalent (' || round(coalesce(sum(cost_micros),0)/11.0) || ' neurons) across ' || count(*) || ' people' from public.ai_usage_daily where day = (now() at time zone 'utc')::date" ;;
  limit)
    [[ "${2:-}" =~ ^[0-9]+$ ]] || die "usage: limit N"; running || die "not running"; settings
    write_env "$ENABLED" "$2"; start_gateway; echo "Daily limit per person is now $2." ;;
  off|on)
    running || die "not running"; settings
    write_env "$([ "$1" = on ] && echo true || echo false)" "$REQUESTS"; start_gateway; echo "AI_ENABLED=$([ "$1" = on ] && echo true || echo false)" ;;
  allow)
    running || die "not running"; email="${2:-}"
    if [ "$email" = "--list" ]; then
      psql_db -Atc "select u.email || case when t.enabled then '' else ' (off)' end from init_ai.testers t join auth.users u on u.id = t.user_id order by t.added_at"
      exit 0
    fi
    [[ "$email" =~ ^[^@\ \']+@[^@\ \']+$ ]] || die "usage: allow EMAIL (sign up in the app first)"
    n="$(psql_db -Atc "insert into init_ai.testers (user_id, note) select id, 'dev backend' from auth.users where lower(email) = lower('$email') on conflict (user_id) do update set enabled = true returning 1" | grep -c 1 || true)"
    [ "$n" = 1 ] && echo "$email may use Milo AI." || die "no account with that email on this stack; sign up in the app first" ;;
  deny)
    running || die "not running"; email="${2:-}"
    [[ "$email" =~ ^[^@\ \']+@[^@\ \']+$ ]] || die "usage: deny EMAIL"
    psql_db -c "delete from init_ai.testers where user_id in (select id from auth.users where lower(email) = lower('$email'))" >/dev/null
    echo "$email is off the allowlist." ;;
  allowlist)
    running || die "not running"; [[ "${2:-}" =~ ^(on|off)$ ]] || die "usage: allowlist on|off"
    psql_db -c "update init_ai.access_policy set require_allowlist = $([ "$2" = on ] && echo true || echo false), updated_at = now()" >/dev/null
    echo "Allowlist $2." ;;
  emergency)
    running || die "not running"; [[ "${2:-}" =~ ^(on|off)$ ]] || die "usage: emergency on|off"
    psql_db -c "update init_ai.access_policy set paused = $([ "$2" = on ] && echo true || echo false), updated_at = now()" >/dev/null
    echo "Emergency pause $2." ;;
  pause) stop_gateway; echo "Gateway stopped. Milo falls back to built-in answers until: scripts/ai-dev-backend.sh resume" ;;
  resume) running || die "not running"; start_gateway; echo "Gateway running again." ;;
  down)
    stop_gateway
    [ -d "$STACK" ] && (cd "$STACK" && supabase stop --no-backup >/dev/null 2>&1 || true)
    rm -f "$ENV_FILE" "$HOME_DIR/gateway.key" "$SETTINGS" "$LOG"
    echo "Stopped; stack data, gateway key and env file deleted. Restore Config/Secrets.Development.xcconfig if you changed it." ;;
  *) sed -n 2,19p "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
