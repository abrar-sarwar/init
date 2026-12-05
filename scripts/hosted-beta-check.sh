#!/usr/bin/env bash
# Friends-beta checks against the HOSTED Supabase project (publishable key only; throwaway accounts, deleted after).
#   1. scripts/hosted_beta_check.py   public API: RLS, 0041/0042/0043, social path, account deletion
#   2. HostedBetaIntegrationTests     the app's own goal sync and beta-report code against the same project
# usage: scripts/hosted-beta-check.sh [Config/Secrets.Development.xcconfig]
set -euo pipefail
cd "$(dirname "$0")/.."
XC="${1:-Config/Secrets.Development.xcconfig}"
pick() { sed -nE "s/^[[:space:]]*$1[[:space:]]*=[[:space:]]*(.*[^[:space:]])[[:space:]]*$/\1/p" "$XC" | head -1 | sed 's/\$()//g'; }
python3 scripts/hosted_beta_check.py --xcconfig "$XC"
INIT_HOSTED_URL="$(pick SUPABASE_URL)" INIT_HOSTED_KEY="$(pick SUPABASE_ANON_KEY)" \
  swift test --package-path Packages/InItKit --filter HostedBetaIntegrationTests 2>&1 | sed 's/\x1b\[[0-9;]*m//g' | grep -E '✔|✘|passed|failed|error' | grep -v '^$'
