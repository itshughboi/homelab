---
tags: [area/backups, type/readme]
reviewed: 2026-12-19
---

# Proxmox and PBS jobs

| File | What | Script | Gets live by |
|---|---|---|---|
| `backup-jobs.json` | Which VMs are backed up, when, and to where, for pve-srv-1 and the mini PC cluster | `scripts/pve-backup-jobs.sh` | On merge |
| `pbs-jobs.json` | On the backup server: how long snapshots are kept, when they are verified, when space is freed | `scripts/pbs-jobs.sh` | `--apply` from the Mac |

Both scripts show the difference with the live side and change nothing without `--apply`. The hourly drift check runs them too.

A new VM is not backed up until its number is in `backup-jobs.json`. What is backed up where, and how to restore it: [docs/Backup-Recovery.md](../docs/Backup-Recovery.md).
