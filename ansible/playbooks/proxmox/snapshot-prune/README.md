# snapshot-prune

Deletes old `ansible-*` snapshots across all Proxmox nodes. Companion to `snapshot-all-vms`.

## What it does

Removes snapshots matching the `ansible-` prefix that are older than `max_age_days` (default: 7). It deletes by default; `-e dry_run=true` only lists what it would delete.

## Run

```sh
# Through Semaphore (template `snapshot-prune`), from the repo root. This deletes.
scripts/semaphore-run.sh snapshot-prune

# By hand from the Mac: preview only
(cd ansible && ansible-playbook playbooks/proxmox/snapshot-prune/main.yaml -e dry_run=true)

# Delete
(cd ansible && ansible-playbook playbooks/proxmox/snapshot-prune/main.yaml)
```

## When to run

It also runs weekly (Sunday 11:00 UTC, `.gitea/workflows/scheduled.yaml`, template `snapshot-prune`). The weekly run deletes (until 2026-12-01 the default was a dry run, so it never deleted anything). By hand: a few days after a maintenance window, once you've confirmed everything is working correctly. Snapshots consume disk on the local Proxmox storage — don't leave them accumulating.

## Notes

- Only removes snapshots matching the `ansible-` prefix — manually created snapshots are untouched
- `max_age_days: 7` — adjust if you want a longer safety window
