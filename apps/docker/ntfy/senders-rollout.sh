#!/usr/bin/env bash
# One-shot, after the merge that switches the senders to their tokens (S-23 step 2, part 2): runs the
# playbooks that put a token where a sender needs it, one after another through Semaphore, and stops
# at the first failure. Each is safe to run again. Asks for the Semaphore API token once (hidden).
#
#   apps/docker/ntfy/senders-rollout.sh
#
# What gets its token here (everything else reads it itself when it runs: the Alertmanagers, CI,
# merge-watch, scheduled-jobs, every playbook's own ntfy post):
#   backup-report-helper, db-dumps, pocket-id-backup, vaultwarden-backup, host-backups,
#   pbs-restore-drill   /etc/backup-report.conf on each host (backup failure messages)
#   proxmox-notifications   the Ntfy targets of both Proxmox installations and PBS
#   setup-torrent           /etc/archivers-ntfy.env for the archivers
# Then: the publish log shows who still posts without a token (apps/docker/ntfy/README.md).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
if [[ -z ${SEMAPHORE_API_TOKEN:-} ]]; then
  printf 'Semaphore API token: ' >&2; read -rs SEMAPHORE_API_TOKEN; echo >&2
fi
export SEMAPHORE_API_TOKEN
trap 'unset SEMAPHORE_API_TOKEN' EXIT
# Several install a backup job and run it once (db-dumps, pocket-id-backup, vaultwarden-backup,
# host-backups): a few minutes. The restore drill only reinstalls (run_now=false).
for t in backup-report-helper db-dumps pocket-id-backup vaultwarden-backup host-backups "pbs-restore-drill run_now=false" \
         proxmox-notifications setup-torrent; do
  echo "== $t"
  # shellcheck disable=SC2086   # $t: the template name and its key=value variables
  scripts/semaphore-run.sh $t || { echo "stopped at $t: fix it, then run this again (the ones before it are done)"; exit 1; }
done
echo "Every sender has its token. Next: the publish log (apps/docker/ntfy/README.md), then deny-all."
