#!/usr/bin/env bash
# InIt AI on the HOSTED Supabase project, step by step. Read-only unless a step is given --yes, and every --yes step
# needs the owner's explicit approval first (docs/ai/hosted-alpha.md). Nothing here runs by itself.
#
#   scripts/ai-hosted-setup.sh check              read-only: applied migrations, functions, secret NAMES, AI pending
#   scripts/ai-hosted-setup.sh plan               read-only: db push dry run (shows exactly what would be applied)
#   scripts/ai-hosted-setup.sh migrate --yes      apply the pending AI migrations (0031, 0040, 0044) with db push
#   scripts/ai-hosted-setup.sh secrets --yes      set gateway secrets, with AI_ENABLED=false (the token never prints)
#   scripts/ai-hosted-setup.sh gateway-key-sql    print the SQL that stores the gateway key's HASH (run it in the SQL editor)
#   scripts/ai-hosted-setup.sh deploy --yes       deploy the ai-gateway Edge Function
#   scripts/ai-hosted-setup.sh enable --yes       AI_ENABLED=true (testers on the allowlist only; 0044)
#   scripts/ai-hosted-setup.sh disable --yes      AI_ENABLED=false: the global kill switch
#
# Environment: SUPABASE_PROJECT_REF (default: the beta project), INIT_AI_SECRETS (file with CLOUDFLARE_ACCOUNT_ID and
# CLOUDFLARE_API_TOKEN; default supabase/functions/.env), AI_USER_DAILY_REQUESTS (default 25).
set -euo pipefail
cd "$(dirname "$0")/.."
REF="${SUPABASE_PROJECT_REF:-gsrjkyklwiviisdonncn}"
SECRETS_SRC="${INIT_AI_SECRETS:-supabase/functions/.env}"
STATE="${INIT_AI_HOSTED_HOME:-$HOME/.init-ai-hosted}"
die() { echo "error: $*" >&2; exit 1; }
# Pushes use a staging copy of the migrations, so one push never carries another session's unapproved file:
#  - this tree's files up to 0044 (0031, 0040, 0044 are the AI set);
#  - files already applied on hosted by other sessions (db push refuses if a remote version has no local file):
#    0045 from this tree, and 0032 from the notification branch (INIT_REMOTE_APPLIED_FROM, "version=git-ref");
#  - anything later only if named in INIT_EXTRA_APPROVED (e.g. "0046").
APPLIED_ELSEWHERE="${INIT_APPLIED_ELSEWHERE:-0045}"
REMOTE_APPLIED_FROM="${INIT_REMOTE_APPLIED_FROM:-0032=6cf3edf}"
stage() {
  local dir="$STATE/push"; rm -rf "$dir"; mkdir -p "$dir/supabase/migrations"
  for f in supabase/migrations/*.sql; do
    n="$(basename "$f" | cut -c1-4)"
    if [ "$n" -le 44 ] 2>/dev/null || [[ " $APPLIED_ELSEWHERE ${INIT_EXTRA_APPROVED:-} " == *" $n "* ]]; then cp "$f" "$dir/supabase/migrations/"; fi
  done
  for pair in $REMOTE_APPLIED_FROM; do
    v="${pair%%=*}"; ref="${pair#*=}"
    path="$(git ls-tree --name-only "$ref" supabase/migrations/ | grep "/${v}_" | head -1)"
    [ -n "$path" ] || die "migration $v not found in $ref (git fetch first)"
    git show "$ref:$path" > "$dir/$path"
  done
  echo "$dir"
}
need_yes() { [ "${2:-}" = "--yes" ] || die "'$1' changes the hosted project. Re-run with --yes only after the owner approved it."; }
quiet() { grep -viE "new version of supabase|recommend updating|deprecated" || true; }

case "${1:-}" in
  check)
    echo "== Project $REF: migrations (local | remote)"
    supabase migration list --remote="$REF" < /dev/null 2>&1 | quiet
    echo "== Edge Functions"
    supabase functions list --remote="$REF" < /dev/null 2>&1 | quiet
    echo "== Secret names (values are never shown)"
    supabase secrets list --remote="$REF" < /dev/null 2>&1 | quiet
    echo "== AI migrations in this branch: $(ls supabase/migrations | grep -E '^(0031|0040|0044)_' | tr '\n' ' ')" ;;
  plan)
    # 0031 and 0040 are older than 0041-0043, which the hosted project already has: db push needs --include-all.
    mkdir -p "$STATE"; chmod 700 "$STATE"; dir="$(stage)"
    echo "== Staged (latest five): $(ls "$dir/supabase/migrations" | tail -5 | tr '\n' ' ')"
    supabase db push --workdir "$dir" --remote="$REF" --include-all --dry-run < /dev/null 2>&1 | quiet ;;
  migrate)
    need_yes "$@"
    ( cd Packages/InItKit && swift test --filter SupabaseSchemaContractTests )
    mkdir -p "$STATE"; chmod 700 "$STATE"; dir="$(stage)"
    supabase db push --workdir "$dir" --remote="$REF" --include-all --yes 2>&1 | quiet
    supabase migration list --remote="$REF" < /dev/null 2>&1 | quiet ;;
  secrets)
    need_yes "$@"
    [ -f "$SECRETS_SRC" ] || die "missing $SECRETS_SRC"
    mkdir -p "$STATE"; chmod 700 "$STATE"
    if [ ! -f "$STATE/gateway.key" ]; then (umask 077 && openssl rand -hex 32 | tr -d '\n' > "$STATE/gateway.key"); fi
    tmp="$(mktemp "$STATE/env.XXXXXX")"; trap 'rm -f "$tmp"' EXIT
    (
      umask 077
      grep -E '^(CLOUDFLARE_ACCOUNT_ID|CLOUDFLARE_API_TOKEN)=' "$SECRETS_SRC"
      echo "AI_ENABLED=false"
      echo "AI_PROVIDER=cloudflare"
      echo "AI_MODEL=@cf/openai/gpt-oss-20b"
      echo "AI_FREE_TIER_ONLY=true"
      echo "AI_USER_DAILY_REQUESTS=${AI_USER_DAILY_REQUESTS:-25}"
      # 11,000 micro-dollars = 1,000 neurons: no single person can use more than ~11% of the 9,000-neuron day.
      echo "AI_USER_DAILY_COST_MICROS=${AI_USER_DAILY_COST_MICROS:-11000}"
      echo "AI_GATEWAY_KEY=$(cat "$STATE/gateway.key")"
    ) > "$tmp"
    [ "$(grep -c '^CLOUDFLARE_' "$tmp")" = 2 ] || die "$SECRETS_SRC needs CLOUDFLARE_ACCOUNT_ID and CLOUDFLARE_API_TOKEN"
    supabase secrets set --remote="$REF" --env-file "$tmp" < /dev/null 2>&1 | quiet | grep -viE "cloudflare_api_token=|ai_gateway_key=" || true
    echo "Secrets set with AI_ENABLED=false. Next: gateway-key-sql, then deploy." ;;
  gateway-key-sql)
    [ -f "$STATE/gateway.key" ] || die "run 'secrets --yes' first (it creates the key)"
    hash="$(shasum -a 256 < "$STATE/gateway.key" | cut -d' ' -f1)"
    echo "-- Run in the Supabase SQL editor of $REF. Only the SHA-256 of the key is stored."
    echo "insert into init_ai.gateway_key (id, key_hash) values (true, '$hash') on conflict (id) do update set key_hash = excluded.key_hash;" ;;
  deploy)
    need_yes "$@"
    supabase functions deploy ai-gateway --remote="$REF" < /dev/null 2>&1 | quiet ;;
  enable|disable)
    need_yes "$@"
    value=$([ "$1" = enable ] && echo true || echo false)
    supabase secrets set --remote="$REF" "AI_ENABLED=$value" < /dev/null 2>&1 | quiet
    echo "AI_ENABLED=$value on $REF. (Allowlist and the database pause in init_ai.access_policy still apply.)" ;;
  *)
    sed -n 2,16p "$0"; exit 2 ;;
esac
