#!/usr/bin/env bash
# merge-watch.sh: deploy on merge, pulled by Athena instead of pushed by CI (Audit-2026-12 S-41).
#
# Run every minute on Athena by a systemd timer (ansible/playbooks/ubuntu/merge-watch). It fetches
# main into its own clone, and when main has moved and CI's "All checks passed" status for the new
# commit is green, it runs scripts/deploy-on-merge.sh and scripts/apply-on-merge.sh for the range
# from the last commit it handled to the new one. Those two scripts start the Semaphore tasks, as
# they did from CI; the difference is where the Semaphore token lives: in SOPS, decrypted here on
# Athena only, sent to Semaphore over localhost. CI holds no Semaphore token.
#
#   MERGE_WATCH_MODE=plan   (default) print what would be deployed and applied, start nothing
#   MERGE_WATCH_MODE=live   deploy and apply; ntfy topic "ci" says when it is live or failed
#
# The first run only records where main is: nothing before that commit is deployed by this script.
# A red or missing CI status: nothing happens and the range waits, so the next green commit deploys
# it all. A failed deploy is not retried (as from CI): ntfy says so, and the next merge carries on.
# Its own errors (no Gitea, no git) go to ntfy at most once an hour.
#
# Needs: git, curl, jq, flock; for live also sops and the homelab age key, and the token in
# ansible/semaphore/merge-watch.sops.yaml (scripts/merge-watch-token.sh). CI's status is read with the
# token in ansible/semaphore/gitea-read.sops.yaml (scripts/gitea-read-token.sh).
# State: ~/.local/state/merge-watch (the clone, the last commit handled, plan.log). To start over
# from main as it is now: delete the file "last" there.
set -euo pipefail
MODE=${MERGE_WATCH_MODE:-plan}
[[ $MODE == plan || $MODE == live ]] || { echo "MERGE_WATCH_MODE must be plan or live"; exit 2; }
GITEA=${GITEA_URL:-http://127.0.0.1:3000}
REPO=hughboi/homelab
STATE=${MERGE_WATCH_STATE:-$HOME/.local/state/merge-watch}
CLONE=$STATE/repo
NTFY=https://ntfy.hughboi.cc/ci
SECRETS=ansible/semaphore/merge-watch.sops.yaml
GITEA_SECRET=ansible/semaphore/gitea-read.sops.yaml
# Fetch the way this host's checkout does: Gitea over SSH with its read-only deploy key
# (ansible/playbooks/docker/repo-checkout). The API below stays on localhost.
ORIGIN=${MERGE_WATCH_ORIGIN:-$(git -C "$(dirname "${BASH_SOURCE[0]}")/.." remote get-url origin)}

mkdir -p "$STATE"
exec 9>"$STATE/lock"
flock -n 9 || exit 0   # a deploy from the last run is still going

alert() {  # alert <title> <body> [click]
  local args=(-sf -m 15 -H "Title: $1" -H "Priority: high" -H "Tags: rotating_light")
  [[ -z ${3:-} ]] || args+=(-H "Click: $3")
  printf 'Authorization: Bearer %s\n' "${NTFY_TOKEN:-}" | curl -H @- "${args[@]}" -d "$2" "$NTFY" >/dev/null || echo "ntfy: could not post"
}
on_error() {  # this script's own failure, at most one ntfy an hour
  local s=$STATE/error-alerted
  if [[ ! -f $s ]] || (( $(date +%s) - $(stat -c %Y "$s") > 3600 )); then
    touch "$s"
    alert "merge-watch on Athena failed" "Line $1. Merges are not being deployed until it works again: journalctl -u merge-watch on Athena."
  fi
}
trap 'on_error $LINENO' ERR

[[ -d $CLONE/.git ]] || git clone --quiet "$ORIGIN" "$CLONE"
cd "$CLONE"
[[ $(git remote get-url origin) == "$ORIGIN" ]] || git remote set-url origin "$ORIGIN"
# ntfy token of sender "ci" (apps/docker/ntfy/senders.tsv), for its own alerts and notify-deploy.sh
NTFY_TOKEN=$(sops -d --extract '["senders"]["ci"]["token"]' ansible/ntfy-senders.sops.yaml 2>/dev/null || true)
export NTFY_TOKEN
git fetch --quiet --prune origin main
NEW=$(git rev-parse origin/main)
rm -f "$STATE/error-alerted"   # Gitea and git work again

if [[ ! -s $STATE/last ]]; then
  echo "$NEW" > "$STATE/last"
  echo "start point: main at ${NEW:0:8}; merges after it are handled from now on ($MODE)"
  exit 0
fi
LAST=$(<"$STATE/last")
[[ $LAST != "$NEW" ]] || exit 0

# CI's verdict on the new main: the "All checks passed" job of the push run.
# Read with the read-only Gitea token (scripts/gitea-read-token.sh); without that file, anonymously,
# which works only while Gitea lets anyone read.
GITEA_READ_TOKEN=""
if [[ -f $GITEA_SECRET ]]; then
  GITEA_READ_TOKEN=$(sops -d --extract '["gitea_read_token"]' "$GITEA_SECRET")
fi
gitea_get() {  # the token goes in on stdin, never as an argument
  if [[ -n $GITEA_READ_TOKEN ]]; then
    printf 'Authorization: token %s\n' "$GITEA_READ_TOKEN" | curl -fsS -m 15 -H @- "$1"
  else
    curl -fsS -m 15 "$1"
  fi
}
if ! st=$(gitea_get "$GITEA/api/v1/repos/$REPO/commits/$NEW/status"); then
  echo "could not read the CI status of ${NEW:0:8}; the next run tries again"; exit 0
fi
ci=$(jq -r '[.statuses[]? | select((.context | startswith("CI / All checks passed")) and (.context | endswith("(push)")))]
            | first | (.status // .state // "none")' <<<"$st")
case $ci in
  success) ;;
  pending|none|null) exit 0 ;;   # CI still running, or not started yet
  *)
    if [[ $(cat "$STATE/red" 2>/dev/null) != "$NEW" ]]; then
      echo "$NEW" > "$STATE/red"
      echo "CI is '$ci' on ${NEW:0:8}: nothing deployed; ${LAST:0:8}..${NEW:0:8} waits for a green main"
    fi
    exit 0 ;;
esac

git checkout --quiet --detach "$NEW"
echo "== ${LAST:0:8}..${NEW:0:8} ($MODE): $(git log -1 --format=%s "$NEW")"
if [[ $MODE == plan ]]; then
  {
    echo "== $(date -Is) ${LAST:0:8}..${NEW:0:8}: $(git log -1 --format=%s "$NEW")"
    bash scripts/deploy-on-merge.sh "$LAST" "$NEW" --plan || echo "(deploy plan failed: $?)"
    bash scripts/apply-on-merge.sh "$LAST" "$NEW" --plan || echo "(apply plan failed: $?)"
  } 2>&1 | tee -a "$STATE/plan.log"
  echo "$NEW" > "$STATE/last"
  exit 0
fi

export SEMAPHORE_URL=http://127.0.0.1:3001
SEMAPHORE_API_TOKEN=$(sops -d --extract '["semaphore_api_token"]' "$SECRETS")
export SEMAPHORE_API_TOKEN
# The range is handled whatever happens next: a failed deploy is reported, not retried every minute.
echo "$NEW" > "$STATE/last"
click="https://gitea.hughboi.cc/$REPO/commit/$NEW"
for step in deploy apply; do
  log=$STATE/$step.out
  if [[ $step == deploy ]]; then kind="Docker deploy"; else kind="Config apply"; fi
  if bash "scripts/$step-on-merge.sh" "$LAST" "$NEW" 2>&1 | tee "$log"; then
    if grep -qE ': deployed in |^To apply \(' "$log"; then
      GITHUB_SERVER_URL=https://gitea.hughboi.cc GITHUB_REPOSITORY=$REPO GITHUB_SHA=$NEW GITHUB_TOKEN="$GITEA_READ_TOKEN" \
        bash scripts/ci/notify-deploy.sh "$kind" || true
    fi
  else
    alert "$kind failed: homelab (${NEW:0:8})" \
      "$kind of ${NEW:0:8} failed on Athena: $(grep -m1 '::error::' "$log" | sed 's/::error:://' || true). Details: journalctl -u merge-watch on Athena." "$click"
  fi
done
unset SEMAPHORE_API_TOKEN GITEA_READ_TOKEN
