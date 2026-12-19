---
tags: [area/backups, type/history]
---

# 2026-10-25: Vaultwarden backups, the options not taken

Moved from `apps/docker/vaultwarden/README.md` when the timer from `ansible/playbooks/vaultwarden/backup.yaml` became the backup (see [the n8n retirement](2026-10-25-vaultwarden-n8n-backups-retired.md) the same day).

## The official Docker example (reference only, never used)

This stops the container to ensure consistency, zips the data directory, transfers it via scp to another host, and then restarts Vaultwarden. Some of the other methods don't require downtime, so this isn't suitable for zero-downtime/automated environments and isn't personally used — kept here for reference.

```bash
#!/bin/bash
docker-compose down
datestamp=$(date +%m-%d-%Y)
backup_dir="/home/hughboi/data/vaultwarden/backups"
zip -9 -r "${backup_dir}/${datestamp}.zip" /home/hughboi/data/vaultwarden/data
scp -i ~/.ssh/id_rsa "${backup_dir}/${datestamp}.zip" hughboi@<10.10.10.5>:~/homelab/vaultwarden/
docker-compose up -d
```

Automate via cron:
```
0 0 * * * /root/transfer_vaultwarden_logs.sh
```

Cleanup script (optional) to keep only the most recent backup:
```bash
#!/bin/bash
cd ~/backups || exit
find . -type f -name '*.zip' ! -mtime -1 -exec rm {} +
```

To restore: unzip the archive back into `/data`, replacing the previous data directory. Always test restores.

## A weekly validation playbook (never built)

> There is no such playbook in the repo. The daily backup script decrypts and checks its own archive on every run, which replaced this plan. Kept as a description of what a fuller test (starting a test container) would do.

Intended to run weekly via Ansible playbook scheduled through Semaphore, doing the same job as "Testing Restores with n8n" above but on a weekly instead of monthly cadence, and against a pinned image instead of `:latest`. The playbook:

- Finds the most recent encrypted backup
- Verifies its SHA256 checksum
- Decrypts and extracts the archive
- Promotes `db-backup.sqlite3` over `db.sqlite3` (mirroring the real restore procedure)
- Spins up a test Vaultwarden container (pinned to the production tag in `compose.yaml`) against the restored data
- Verifies the `/alive` and `/api/config` endpoints respond
- Runs `PRAGMA integrity_check` on the restored database
- Sends a success/failure notification via ntfy

---
