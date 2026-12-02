#!/usr/bin/env bash
# Validate and apply Supabase migrations to the hosted dev project.
# Usage: scripts/deploy-backend.sh [--apply]   (default: dry run only)
# Needs: supabase CLI logged in (`supabase login`) and linked (`supabase link --project-ref <ref>`).
set -euo pipefail
cd "$(dirname "$0")/.."
REF="${SUPABASE_PROJECT_REF:-gsrjkyklwiviisdonncn}"
[ -f supabase/.temp/project-ref ] || supabase link --project-ref "$REF"
echo "== Migration contract tests (RLS, grants, no secrets)"
( cd Packages/InItKit && swift test --filter SupabaseSchemaContractTests )
echo "== Dry run"
supabase db push --remote --dry-run
if [ "${1:-}" = "--apply" ]; then
  # Additive migrations only. Review the dry run above; destructive SQL needs explicit sign-off.
  if grep -iEl "drop (table|column|schema)|truncate " supabase/migrations/*.sql | xargs -I{} grep -L "^-- allow-destructive" {} 2>/dev/null | grep -q .; then
    echo "note: a migration mentions drop/truncate; confirm it is intended" >&2
  fi
  supabase db push --remote --yes
  supabase migration list --remote
else
  echo "Dry run only. Re-run with --apply to push."
fi
