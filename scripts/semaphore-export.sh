#!/usr/bin/env bash
# Read-only look at what is configured in Semaphore (project 1): task templates, schedules,
# inventories, repositories, variable groups and key names. It changes nothing in Semaphore.
#
#   scripts/semaphore-export.sh            prints a summary without any secret value, and keeps
#                                          the raw answers in talos/lab/rendered/semaphore-export/
#                                          (gitignored: a variable group can hold secret values)
#
# The summary shows NAMES of variables only, never their values, so it is safe to paste or commit.
# Token: SEMAPHORE_API_TOKEN, or a hidden prompt (Semaphore: user menu -> API Tokens; make one
# for the occasion and delete it afterwards). Needs curl and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
# HTTPS through the edge: the API token never crosses the LAN in plain text.
URL=${SEMAPHORE_URL:-https://semaphore.hughboi.cc}; P=${SEMAPHORE_PROJECT_ID:-1}
OUT=talos/lab/rendered/semaphore-export
TOK=${SEMAPHORE_API_TOKEN:-}
[[ -n $TOK ]] || { printf 'Semaphore API token: ' >&2; read -rs TOK; echo >&2; }
trap 'unset TOK' EXIT
mkdir -p "$OUT"; chmod 700 "$OUT"
get() { curl -fsS -m 30 -H "Authorization: Bearer $TOK" "$URL/api/project/$P$1"; }
for what in templates schedules inventory repositories environment views keys; do
  get "/$what" > "$OUT/$what.json" 2>/dev/null || { echo "[]" > "$OUT/$what.json"; echo "(could not read /$what)" >&2; }
done
chmod 600 "$OUT"/*.json

echo "== templates ($(jq length "$OUT/templates.json"))"
jq -c '.[] | {id, name, playbook, inventory_id, repository_id, environment_id, view_id, type: (.type // ""), app: (.app // ""),
  arguments: (.arguments // ""), limit: (.limit // ""), allow_override_args_in_task: (.allow_override_args_in_task // false),
  allow_override_limit: (.allow_override_limit // null), suppress_success_alerts: (.suppress_success_alerts // false),
  survey_vars: [(.survey_vars // [])[] | {name, required: (.required // false), type: (.type // "")}],
  task_params: (.task_params // null), description: (.description // "")}' "$OUT/templates.json"
echo "== schedules ($(jq length "$OUT/schedules.json"))"
jq -c '.[] | {id, name: (.name // ""), template_id, cron_format, active: (.active // null)}' "$OUT/schedules.json"
echo "== inventories"
jq -c '.[] | {id, name, type, inventory: (if .type == "file" then .inventory else "(not shown)" end), ssh_key_id, repository_id: (.repository_id // null)}' "$OUT/inventory.json"
echo "== repositories"
jq -c '.[] | {id, name, git_url, git_branch, ssh_key_id}' "$OUT/repositories.json"
echo "== variable groups (names of the variables only)"
jq -c '.[] | {id, name,
  json_keys: ((.json // "{}") | (try fromjson catch {}) | keys),
  env_keys: ((.env // "{}") | (try fromjson catch {}) | keys),
  secrets: [(.secrets // [])[] | {name, type}]}' "$OUT/environment.json"
echo "== views"
jq -c '.[] | {id, title, position}' "$OUT/views.json"
echo "== keys (name and type only)"
jq -c '.[] | {id, name, type}' "$OUT/keys.json"
echo
echo "raw answers: $OUT/ (gitignored; do not paste those)"
