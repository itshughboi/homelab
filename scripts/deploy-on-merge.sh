#!/usr/bin/env bash
# deploy-on-merge.sh <before-sha> <after-sha> [--plan]
#
# Run by merge-watch on Athena (scripts/merge-watch.sh) once ci-ok is green for a merge to main that
# touches apps/docker/ or docs/. Re-run a range: ansible/playbooks/ubuntu/merge-watch/README.md.
# Works out which services changed between the two commits, looks each one up in
# apps/docker/deploy-targets.txt, and starts the matching Semaphore task (sops-deploy with the
# right Limit, or bind9-deploy). One service at a time; waits for each task and stops at the first
# failure, so the CI job goes red and nothing after it is deployed. Each sops-deploy task gets the
# commit CI tested (deploy_sha) and skips a service whose files main has changed again since: the
# newer commit's own deploy, after its CI, handles it.
#
# --plan prints what it would do and calls nothing (run it locally to check a range of commits;
# needs bash 4+, e.g. Homebrew's, and MAP_FROM=HEAD for commits from before the map existed):
#   MAP_FROM=HEAD scripts/deploy-on-merge.sh HEAD~3 HEAD --plan
#
# Needs: SEMAPHORE_URL (the workflow sets http://10.10.10.8:3001) and SEMAPHORE_API_TOKEN (secret). SEMAPHORE_PROJECT_ID defaults
# to 1. Don't make it a secret: Gitea masks every secret's value in all CI logs, and a secret "1"
# turns every 1 in every log into ***.
# Changes under docs/ redeploy the docs site (apps/docker/docs, built from docs/ on dock-prod).
# Changes that only touch *.md files, top-level files in apps/docker/, or apps/docker/_sunset/ deploy
# nothing. A removed service directory is reported (its containers are still running: take it down
# by hand) but not treated as a failure.
set -euo pipefail

BEFORE=${1:?usage: deploy-on-merge.sh <before-sha> <after-sha> [--plan]}
AFTER=${2:?usage: deploy-on-merge.sh <before-sha> <after-sha> [--plan]}
PLAN=${3:-}
MAP=apps/docker/deploy-targets.txt
SEMAPHORE_PROJECT_ID=${SEMAPHORE_PROJECT_ID:-1}
TASK_TIMEOUT=${TASK_TIMEOUT:-1200}   # seconds per Semaphore task (image pulls, bind9's sandbox)

# A new branch or a force-push has no usable "before": diff against the parent instead.
if [[ $BEFORE =~ ^0+$ ]] || ! git cat-file -e "${BEFORE}^{commit}" 2>/dev/null; then
  BEFORE="${AFTER}~1"
fi

# MAP_FROM: read the map from another commit (only for --plan tests of commits older than the map).
MAP_FROM=${MAP_FROM:-$AFTER}
git cat-file -e "$MAP_FROM:$MAP" 2>/dev/null || { echo "::error::$MAP missing at ${MAP_FROM:0:8}"; exit 1; }
declare -A HOST MODE NOTE
ORDER=()
while read -r svc host mode note; do
  [[ -z $svc || $svc == \#* ]] && continue
  HOST[$svc]=$host; MODE[$svc]=$mode; NOTE[$svc]=$note; ORDER+=("$svc")
done < <(git show "$MAP_FROM:$MAP")

declare -A WANT NOTED
unmapped=()
while read -r f; do
  # The docs site (apps/docker/docs) is built from docs/: any change there redeploys it
  if [[ $f == docs/* && $f != docs/hugo/content/* && -n ${MODE[docs]:-} ]]; then WANT[docs]=1; continue; fi
  # apps/docker/sunset/ is the folder's name before 2026-10-24 (its move to _sunset/ lists old paths)
  [[ -z $f || $f == apps/docker/_sunset/* || $f == apps/docker/sunset/* || $f == *.md ]] && continue
  rest=${f#apps/docker/}
  [[ $rest == */* ]] || continue   # top-level file (deploy-targets.txt, README...)
  match=""
  for svc in "${ORDER[@]}"; do
    [[ $rest == "$svc"/* && ${#svc} -gt ${#match} ]] && match=$svc
  done
  if [[ -n $match ]]; then WANT[$match]=1; continue; fi
  dir=${rest%%/*}
  if ! git cat-file -e "$AFTER:apps/docker/$dir" 2>/dev/null; then
    [[ -n ${NOTED[$dir]:-} ]] && continue
    NOTED[$dir]=1
    echo "::notice::apps/docker/$dir was removed or moved: its containers keep running until you take them down (docker compose -p $dir down on its host)"
  else
    unmapped+=("$dir")
  fi
done < <(git diff --no-renames --name-only "$BEFORE" "$AFTER" -- apps/docker/ docs/)   # --no-renames: a move to _sunset/ lists the old path too

if ((${#unmapped[@]})); then
  echo "::error::not in $MAP: $(printf '%s\n' "${unmapped[@]}" | sort -u | tr '\n' ' ')- add a line saying where it runs and how to deploy it"
  exit 1
fi

todo=()
for svc in "${ORDER[@]}"; do [[ -n ${WANT[$svc]:-} ]] && todo+=("$svc"); done
if ((${#todo[@]} == 0)); then echo "No service changes to deploy (${BEFORE:0:8}..${AFTER:0:8})."; exit 0; fi
echo "Changed services (${BEFORE:0:8}..${AFTER:0:8}): ${todo[*]}"

api() {  # api <METHOD> <path> [json]  (token never printed)
  local args=(-sS --fail-with-body -m 30 -X "$1" -H "Authorization: Bearer $SEMAPHORE_API_TOKEN" -H "Content-Type: application/json")
  [[ -n ${3:-} ]] && args+=(--data "$3")
  curl "${args[@]}" "${SEMAPHORE_URL%/}/api/project/$SEMAPHORE_PROJECT_ID$2"
}

if [[ $PLAN != --plan ]]; then
  : "${SEMAPHORE_URL:?} ${SEMAPHORE_API_TOKEN:?}"
  templates=$(api GET /templates)
fi
template_id() { jq -er --arg n "$1" '.[] | select(.name == $n) | .id' <<<"$templates"; }

run_task() {  # run_task <service> <template-name> <body-json>
  local svc=$1 name=$2 body=$3 tid id status fails=0 start
  tid=$(template_id "$name") || { echo "::error::no Semaphore template named $name"; return 1; }
  id=$(api POST /tasks "$(jq -c --argjson t "$tid" '. + {template_id: $t}' <<<"$body")" | jq -er .id)
  echo "  Semaphore task $id ($name): ${SEMAPHORE_URL%/}/project/$SEMAPHORE_PROJECT_ID/history?t=$id"
  start=$(date +%s)
  while :; do
    sleep 10
    # Tolerate a few failed polls: deploying traefik briefly takes down the URL we poll through.
    if ! status=$(api GET "/tasks/$id" 2>/dev/null | jq -er .status); then
      ((++fails > 6)) && { echo "::error::lost contact with Semaphore while task $id was running"; return 1; }
      continue
    fi
    fails=0
    case $status in
      success) echo "  $svc: deployed in $(( $(date +%s) - start ))s"; return 0 ;;
      error|stopped|failed|rejected)
        echo "::error::$svc: Semaphore task $id ended '$status'. Last lines:"
        api GET "/tasks/$id/output" | jq -r '.[].output' | tail -40
        return 1 ;;
    esac
    if (( $(date +%s) - start > TASK_TIMEOUT )); then
      echo "::error::$svc: task $id still '$status' after ${TASK_TIMEOUT}s"; return 1
    fi
  done
}

for svc in "${todo[@]}"; do
  host=${HOST[$svc]} mode=${MODE[$svc]}
  echo "== $svc ($mode on $host)"
  case $mode in
    sops|plain)
      # deploy_sha: the commit CI tested; sops-deploy refuses to ship newer files for the service.
      env=$(jq -c -n --arg s "$svc" --arg p "$mode" --arg sha "$AFTER" '{service: $s, deploy_sha: $sha} + (if $p == "plain" then {allow_no_secrets: "true"} else {} end)')
      body=$(jq -c -n --arg e "$env" --arg h "$host" '{environment: $e, params: {limit: [$h]}}')
      tmpl=sops-deploy ;;
    bind9)
      body='{"environment": "{}"}'; tmpl=bind9-deploy ;;
    manual)
      echo "::warning::$svc changed but is deployed by hand: ${NOTE[$svc]}"; continue ;;
    *)
      echo "::error::$svc: unknown mode '$mode' in $MAP"; exit 1 ;;
  esac
  if [[ $PLAN == --plan ]]; then echo "  would start $tmpl: $body"; continue; fi
  run_task "$svc" "$tmpl" "$body" || { echo "::error::stopped at $svc; not deployed: everything after it in: ${todo[*]}"; exit 1; }
done
