#!/usr/bin/env bash
# scheduled-jobs.sh CADENCE|TEMPLATE: start the Semaphore templates listed for a cadence (weekly,
# monthly, quarterly) in ansible/semaphore/scheduled-jobs.tsv, one after another, or one template
# from that list by name (every line of it: ubuntu-update has one per host). Run by the scheduled-jobs timers on Athena
# (ansible/playbooks/ubuntu/scheduled-jobs); by hand on Athena from ~/homelab:
#
#   scripts/scheduled-jobs.sh monthly
#   scripts/scheduled-jobs.sh proxmox-sso          (with the vars its line gives, e.g. rotate=true)
#
# The Semaphore token is merge-watch's (ansible/semaphore/merge-watch.sops.yaml), decrypted here
# and sent to Semaphore over localhost only: CI holds no Semaphore token (Audit-2026-12-09 S-49).
# A failed job pings ntfy topic ci and the run carries on with the next one; the exit code is
# non-zero if any failed, so the systemd unit shows failed too (HostSystemdUnitFailed).
# Needs: curl, jq, sops and the homelab age key.
set -euo pipefail
cd "$(dirname "$0")/.."
WANT=${1:?usage: scheduled-jobs.sh weekly|monthly|quarterly|TEMPLATE}
LIST=ansible/semaphore/scheduled-jobs.tsv
SECRETS=ansible/semaphore/merge-watch.sops.yaml
NTFY=https://ntfy.hughboi.cc/ci

export SEMAPHORE_URL=${SEMAPHORE_URL:-http://127.0.0.1:3001}
if [[ -z ${SEMAPHORE_API_TOKEN:-} ]]; then
  SEMAPHORE_API_TOKEN=$(sops -d --extract '["semaphore_api_token"]' "$SECRETS")
fi
export SEMAPHORE_API_TOKEN
# ntfy token of sender "ci" (apps/docker/ntfy/senders.tsv)
NTFY_TOKEN=$(sops -d --extract '["senders"]["ci"]["token"]' ansible/ntfy-senders.sops.yaml 2>/dev/null || true)
trap 'unset SEMAPHORE_API_TOKEN NTFY_TOKEN' EXIT

ran=0 failed=()
while IFS=$'\t' read -r cadence template vars; do
  [[ -z $cadence || $cadence == \#* ]] && continue
  [[ $WANT == "$cadence" || $WANT == "$template" ]] || continue
  ((++ran))
  [[ ${vars:--} == - ]] && vars=""
  echo "== $template ($cadence${vars:+, $vars})"
  # limit=HOST is the task's host limit, not a variable (ubuntu-update refuses to run without one)
  args=() job=$template
  for w in $vars; do
    if [[ $w == limit=* ]]; then args+=(--limit "${w#limit=}"); job="$template@${w#limit=}"; else args+=("$w"); fi
  done
  if ! bash scripts/semaphore-run.sh "$template" --show 40 ${args[@]+"${args[@]}"}; then
    failed+=("$job")
    # No token, no post: an anonymous publish is refused soon (S-23) and raises NtfyAnonymousPublish now
    [[ -n $NTFY_TOKEN ]] && printf 'Authorization: Bearer %s\n' "$NTFY_TOKEN" | curl -sf -m 15 -H @- -H "Title: Scheduled job failed: $job" -H "Priority: high" -H "Tags: rotating_light" \
      -d "$job ($cadence) failed. Its log is in Semaphore; the run: journalctl -u scheduled-jobs@$cadence on Athena." \
      "$NTFY" >/dev/null || echo "ntfy: could not post (no sender token, or ntfy refused it)"
  fi
done < "$LIST"

((ran > 0)) || { echo "nothing in $LIST for '$WANT'"; exit 2; }
if ((${#failed[@]})); then echo "failed: ${failed[*]}"; exit 1; fi
echo "all $ran done"
