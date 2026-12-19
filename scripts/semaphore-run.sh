#!/usr/bin/env bash
# Starts one Semaphore task template by name, waits for it, and exits non-zero if it fails.
# Used by scripts/scheduled-jobs.sh (the timers on Athena) and usable by hand.
#
#   scripts/semaphore-run.sh docker-image-prune
#   scripts/semaphore-run.sh sops-deploy --limit dock-prod service=traefik
#   scripts/semaphore-run.sh audit-users --show 60        (print the last 60 lines of the task log)
#
# key=value pairs become the task's variables (the template must ask for them); --limit needs a
# template that allows it. The template's own settings are in ansible/semaphore/templates.json.
# Needs SEMAPHORE_API_TOKEN (or asks, hidden) and curl and jq. SEMAPHORE_URL defaults to https://semaphore.hughboi.cc.
set -euo pipefail
NAME=${1:?usage: semaphore-run.sh TEMPLATE [--limit HOST] [--show N] [key=value ...]}; shift
# HTTPS through the edge: the API token never crosses the LAN in plain text.
URL=${SEMAPHORE_URL:-https://semaphore.hughboi.cc}; P=${SEMAPHORE_PROJECT_ID:-1}
TIMEOUT=${TASK_TIMEOUT:-1800}; LIMIT=""; SHOW=15; vars='{}'
while (($#)); do
  case $1 in
    --limit) LIMIT=${2:?--limit needs a host}; shift 2 ;;
    --show) SHOW=${2:?--show needs a number}; shift 2 ;;
    *=*) vars=$(jq -c --arg k "${1%%=*}" --arg v "${1#*=}" '. + {($k): $v}' <<<"$vars"); shift ;;
    *) echo "unknown argument: $1"; exit 2 ;;
  esac
done
TOK=${SEMAPHORE_API_TOKEN:-}
[[ -n $TOK ]] || { printf 'Semaphore API token: ' >&2; read -rs TOK; echo >&2; }
trap 'unset TOK' EXIT
api() { local a=(-sS --fail-with-body -m 30 -X "$1" -H "Authorization: Bearer $TOK" -H "Content-Type: application/json"); [[ -n ${3:-} ]] && a+=(--data "$3"); curl "${a[@]}" "$URL/api/project/$P$2"; }
tid=$(api GET /templates | jq -er --arg n "$NAME" '.[] | select(.name == $n) | .id') || { echo "::error::no Semaphore template named $NAME (ansible/semaphore/templates.json, scripts/semaphore-templates.sh --apply)"; exit 1; }
body=$(jq -c -n --argjson t "$tid" --arg e "$vars" --arg l "$LIMIT" '{template_id: $t, environment: $e} + (if $l == "" then {} else {params: {limit: [$l]}} end)')
id=$(api POST /tasks "$body" | jq -er .id)
echo "Semaphore task $id ($NAME): ${URL%/}/project/$P/history?t=$id"
start=$(date +%s); fails=0
while :; do
  sleep 10
  if ! status=$(api GET "/tasks/$id" 2>/dev/null | jq -er .status); then
    ((++fails > 6)) && { echo "::error::lost contact with Semaphore while task $id was running"; exit 1; }
    continue
  fi
  fails=0
  case $status in
    success) echo "$NAME: finished in $(( $(date +%s) - start ))s"; api GET "/tasks/$id/output" | jq -r '.[].output' | tail -n "$SHOW"; exit 0 ;;
    error|stopped|failed|rejected)
      echo "::error::$NAME: Semaphore task $id ended '$status'. Last lines:"
      api GET "/tasks/$id/output" | jq -r '.[].output' | tail -60
      exit 1 ;;
  esac
  (( $(date +%s) - start > TIMEOUT )) && { echo "::error::$NAME: task $id still '$status' after ${TIMEOUT}s"; exit 1; }
done
