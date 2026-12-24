#!/usr/bin/env bash
# apply-on-merge.sh <before-sha> <after-sha> [--plan]
#
# Run by merge-watch on Athena (scripts/merge-watch.sh) once CI's ci-ok is green for a merge to main.
# Works out which "config as a file" changed between the two commits and starts the Semaphore
# task that applies it, one at a time, waiting for each; the first failure stops the run and
# merge-watch reports it to ntfy. Nothing here holds a credential that can change anything: Semaphore
# runs the playbook on Athena, and Athena decrypts the write secret.
#
#   file                              Semaphore template   variables
#   network/tailscale/policy.hujson   tailscale-apply      what=policy
#   network/tailscale/dns.json        tailscale-apply      what=dns
#   network/dns/hughboi.cc.tsv        dns-records          apply=true
#   network/unifi/networks.tsv        unifi-apply          what=networks
#   network/unifi/dhcp.tsv            unifi-apply          what=dhcp
#   network/unifi/wifi.tsv            unifi-apply          what=wifi
#   network/unifi/firewall.yaml       unifi-apply          what=firewall
#   network/unifi/clients.tsv         unifi-apply          what=clients
# The UniFi files go in that order: a new network exists before its DHCP, firewall or clients.
#   proxmox/backup-jobs.json          proxmox-jobs         what=backup-jobs
#   proxmox/pbs-jobs.json             proxmox-jobs         what=pbs-jobs
#   .gitea/images/ansible/Dockerfile  ci-image             -
#   ansible/requirements.yaml         ci-image             -   (the CI image's collections)
#   apps/setbook/ (Dockerfile, api/, web/, fieldkit/)  setbook-image  -   (the app's image; the pod still needs a restart)
#   apps/liftr/ (Dockerfile, *.go, go.mod, go.sum, web/)  liftr-image  -   (the app's image; the pod still needs a restart)
#
# --plan prints what it would start and calls nothing.
# Needs SEMAPHORE_URL and SEMAPHORE_API_TOKEN (as scripts/deploy-on-merge.sh), curl and jq.
set -euo pipefail
BEFORE=${1:?usage: apply-on-merge.sh <before-sha> <after-sha> [--plan]}
AFTER=${2:?usage: apply-on-merge.sh <before-sha> <after-sha> [--plan]}
PLAN=${3:-}
SEMAPHORE_PROJECT_ID=${SEMAPHORE_PROJECT_ID:-1}
TASK_TIMEOUT=${TASK_TIMEOUT:-600}
if [[ $BEFORE =~ ^0+$ ]] || ! git cat-file -e "${BEFORE}^{commit}" 2>/dev/null; then BEFORE="${AFTER}~1"; fi
SHA=$(git rev-parse "$AFTER")
changed=$(git diff --name-only "$BEFORE" "$AFTER")
# One entry per thing to apply: label|Semaphore template|the task's variables (JSON).
todo=()
grep -qxF network/tailscale/policy.hujson <<<"$changed" && todo+=("tailscale policy|tailscale-apply|$(jq -c -n --arg s "$SHA" '{what: "policy", sha: $s}')")
grep -qxF network/tailscale/dns.json <<<"$changed" && todo+=("tailscale dns|tailscale-apply|$(jq -c -n --arg s "$SHA" '{what: "dns", sha: $s}')")
grep -qxF network/dns/hughboi.cc.tsv <<<"$changed" && todo+=("dns records|dns-records|$(jq -c -n --arg s "$SHA" '{apply: "true", sha: $s}')")
for u in networks.tsv dhcp.tsv wifi.tsv firewall.yaml clients.tsv; do
  grep -qxF "network/unifi/$u" <<<"$changed" && todo+=("unifi ${u%.*}|unifi-apply|$(jq -c -n --arg w "${u%.*}" --arg s "$SHA" '{what: $w, sha: $s}')")
done
for p in backup-jobs pbs-jobs; do
  grep -qxF "proxmox/$p.json" <<<"$changed" && todo+=("proxmox $p|proxmox-jobs|$(jq -c -n --arg w "$p" '{what: $w}')")
done
grep -qxE '\.gitea/images/ansible/Dockerfile|ansible/requirements\.yaml' <<<"$changed" && todo+=("ci image|ci-image|{}")
grep -qE '^apps/setbook/(Dockerfile$|api/|web/|fieldkit/)' <<<"$changed" && todo+=("setbook image|setbook-image|{}")
grep -qE '^apps/liftr/(Dockerfile$|[^/]*\.go$|go\.(mod|sum)$|web/)' <<<"$changed" && todo+=("liftr image|liftr-image|{}")
if ((${#todo[@]} == 0)); then echo "Nothing to apply (${BEFORE:0:8}..${AFTER:0:8})."; exit 0; fi
echo "To apply (${BEFORE:0:8}..${AFTER:0:8}):"; printf '  %s\n' "${todo[@]%%|*}"

api() {  # api <METHOD> <path> [json]  (token never printed)
  local args=(-sS --fail-with-body -m 30 -X "$1" -H "Authorization: Bearer $SEMAPHORE_API_TOKEN" -H "Content-Type: application/json")
  [[ -n ${3:-} ]] && args+=(--data "$3")
  curl "${args[@]}" "${SEMAPHORE_URL%/}/api/project/$SEMAPHORE_PROJECT_ID$2"
}
if [[ $PLAN != --plan ]]; then
  : "${SEMAPHORE_URL:?} ${SEMAPHORE_API_TOKEN:?}"
  templates=$(api GET /templates)
fi
for entry in "${todo[@]}"; do
  IFS='|' read -r what tmpl env <<<"$entry"
  echo "== $what"
  if [[ $PLAN == --plan ]]; then echo "  would start $tmpl: $env"; continue; fi
  tid=$(jq -er --arg n "$tmpl" '.[] | select(.name == $n) | .id' <<<"$templates") \
    || { echo "::error::no Semaphore template named $tmpl (ansible/semaphore/templates.json, scripts/semaphore-templates.sh --apply)"; exit 1; }
  id=$(api POST /tasks "$(jq -c -n --arg e "$env" --argjson t "$tid" '{template_id: $t, environment: $e}')" | jq -er .id)
  echo "  Semaphore task $id: ${SEMAPHORE_URL%/}/project/$SEMAPHORE_PROJECT_ID/history?t=$id"
  start=$(date +%s); fails=0
  while :; do
    sleep 5
    if ! status=$(api GET "/tasks/$id" 2>/dev/null | jq -er .status); then
      ((++fails > 6)) && { echo "::error::lost contact with Semaphore while task $id was running"; exit 1; }
      continue
    fi
    fails=0
    case $status in
      success) echo "  applied in $(( $(date +%s) - start ))s"; api GET "/tasks/$id/output" | jq -r '.[].output' | grep -E 'applied|in sync|done:|formatting|NOT|update (add|delete)|changed\.|would change' | tail -12 || true; break ;;
      error|stopped|failed|rejected)
        echo "::error::$what: Semaphore task $id ended '$status'. Last lines:"
        api GET "/tasks/$id/output" | jq -r '.[].output' | tail -40
        exit 1 ;;
    esac
    (( $(date +%s) - start > TASK_TIMEOUT )) && { echo "::error::task $id still '$status' after ${TASK_TIMEOUT}s"; exit 1; }
  done
done
