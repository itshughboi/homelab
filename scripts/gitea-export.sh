#!/usr/bin/env bash
# Read-only snapshot of this repo's Gitea state, for a review session: open and recently closed
# issues and pull requests, the comments of the open issues, labels, milestones, branch
# protection, webhooks (without secrets) and the NAMES of the Actions secrets.
#
#   scripts/gitea-export.sh            writes talos/lab/rendered/export/*.json (gitignored)
#   OUT=/some/dir scripts/gitea-export.sh
#
# Token: scripts/gitea-lib.sh. Changes nothing in Gitea.
set -euo pipefail
cd "$(dirname "$0")/.."
OUT=${OUT:-talos/lab/rendered/export}
# shellcheck source=scripts/gitea-lib.sh
. scripts/gitea-lib.sh
trap 'unset TOK' EXIT
mkdir -p "$OUT/comments"; rm -f "$OUT"/comments/*.json
# Gitea gives at most 50 a page: read pages until one comes back short (there were 52 open, 2026-12-14)
pages() { local p=1 chunk all='[]'; while :; do chunk=$(api GET "$1&limit=50&page=$p"); all=$(jq -c -n --argjson a "$all" --argjson c "$chunk" '$a + $c'); (( $(jq length <<<"$chunk") == 50 )) || break; p=$((p + 1)); done; printf '%s\n' "$all"; }
pages "/issues?state=open&type=issues" > "$OUT/issues-open.json"
api GET "/issues?state=closed&type=issues&limit=30" > "$OUT/issues-closed.json"
api GET "/pulls?state=open&limit=50" > "$OUT/pulls-open.json"
api GET "/pulls?state=closed&limit=30" > "$OUT/pulls-closed.json"
api GET "/labels?limit=50" > "$OUT/labels.json"
api GET "/milestones?state=all&limit=50" > "$OUT/milestones.json"
api GET "/actions/tasks?limit=40" > "$OUT/actions-runs.json" 2>/dev/null || echo '{}' > "$OUT/actions-runs.json"
api GET /branch_protections > "$OUT/branch-protections.json" 2>/dev/null || echo '[]' > "$OUT/branch-protections.json"
api GET /actions/secrets > "$OUT/actions-secrets.json" 2>/dev/null || echo '[]' > "$OUT/actions-secrets.json"
{ api GET /hooks 2>/dev/null || echo '[]'; } | jq '[.[] | {type, active, events, url: .config.url}]' > "$OUT/hooks.json"
for n in $(jq -r '.[].number' "$OUT/issues-open.json"); do api GET "/issues/$n/comments" > "$OUT/comments/$n.json"; done
echo "open issues: $(jq length "$OUT/issues-open.json")  open PRs: $(jq length "$OUT/pulls-open.json")  -> $OUT"
