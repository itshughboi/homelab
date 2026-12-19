---
tags: [area/ansible, type/readme]
---

# snapshot-prune

Deletes old `ansible-*` snapshots across all Proxmox nodes. Companion to `snapshot-all-vms`.

## What it does

Removes snapshots matching the `ansible-` prefix that are older than `max_age_days` (default: 7). It deletes by default; `-e dry_run=true` (or `--check`) only lists what it would delete. The work is done by `files/snapshot-prune.py` on each host; a delete that fails makes the run fail.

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

It also runs weekly (Sunday 04:00 Denver, `ansible/semaphore/scheduled-jobs.tsv`, template `snapshot-prune`). The weekly run deletes (until 2026-12-01 the default was a dry run, and until 2026-12-10 the script crashed on every run while the job stayed green, so nothing was ever deleted: the first working run removes every `ansible-*` snapshot older than 7 days). By hand: a few days after a maintenance window, once you've confirmed everything is working correctly. Snapshots consume disk on the local Proxmox storage — don't leave them accumulating.

## Notes

- Only removes snapshots matching the `ansible-` prefix — manually created snapshots are untouched
- `max_age_days: 7` — adjust if you want a longer safety window
