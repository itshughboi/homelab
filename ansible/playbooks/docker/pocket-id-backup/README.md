# pocket-id-backup

Pocket ID is the single sign-on for everything (Talos UIs, Vaultwarden, Proxmox), and all of it lives
in one SQLite file: your user, your passkeys, the OIDC clients and their secrets, the signing keys.
Losing it means registering every passkey again and re-creating every client. This keeps a copy on
Athena that's at most 15 minutes old, and proves every day that it can be restored.

| Where | What | When |
|---|---|---|
| dock-prod | `pocket-id-snapshot`: SQLite online backup (consistent while Pocket ID runs), integrity check, + `uploads/` → `pocket-id-<UTC time>.tar.gz` → Athena | every 15 min (`pocket-id-snapshot.timer`) |
| Athena | `/home/hughboi/backups/pocket-id/`: the snapshots | |
| Athena | `pocket-id-snapshot-check`: keep 2 days of every snapshot + 30 dailies, unpack the newest and test it (integrity, users, OIDC clients), fail if it's over 1 hour old | daily 06:30 |

The upload key on dock-prod (`~hughboi/.ssh/pocket-id-backup`) can only write into that one folder
on Athena (`rrsync -wo` in Athena's `authorized_keys`: no shell, no reading, no forwarding).

**Not a standby.** A second Pocket ID at another address can't serve your logins: passkeys are bound
to `pocket.hughboi.cc`, and every app trusts exactly that issuer. Recovery means putting the data back
behind the same name.

The database is useless without `ENCRYPTION_KEY`, which is in git: `apps/docker/pocket-id/.env.sops`.

## Run it

```sh
cd ansible
ansible-playbook playbooks/docker/pocket-id-backup/main.yaml
# with a stale-backup alert: make a check at healthchecks.io (period 15 min, grace 45 min) and
ansible-playbook playbooks/docker/pocket-id-backup/main.yaml -e pocket_id_snapshot_ping_url=https://hc-ping.com/<uuid>
```

It installs both sides, takes and ships one snapshot, runs the Athena check, and fails if either
fails. Re-running is safe.

**Live since 2026-10-21.** First snapshot `pocket-id-20261021T0702Z.tar.gz` (252 KB; test restore:
1 user, 4 OIDC clients).

**Stale-backup alert:** healthchecks.io check *pocket-id-snapshot* (period 15 min, grace 45 min,
notifications like the other checks). Every successful snapshot pings it; a failed one pings
`/fail`. The ping URL is stored only on dock-prod in `/etc/pocket-id-snapshot.ping` (hughboi, 0600),
not in git, since the repo is mirrored publicly and anyone with the URL could silence the alert. Re-runs
without `-e pocket_id_snapshot_ping_url` keep the existing file. To change it, re-run with the new
URL. To remove it, `sudo rm /etc/pocket-id-snapshot.ping`.

Verified at install: the upload key gets `rrsync error: SSH_ORIGINAL_COMMAND does not run rsync`
for a shell and a protocol error for any read: it can only write into the backup folder.

Check by hand:

```sh
ssh dock-prod 'systemctl list-timers pocket-id-snapshot.timer; journalctl -u pocket-id-snapshot -n 5 -o cat'
ssh athena 'ls -lt ~/backups/pocket-id | head; /usr/local/sbin/pocket-id-snapshot-check'
```

## Restore

Same steps whether the database is corrupted, deleted, or dock-prod is rebuilt.

1. Pick the snapshot (newest, or the last one before the problem started):
   `ssh athena 'ls -lt ~/backups/pocket-id | head'`
2. Stop Pocket ID on dock-prod: `cd ~/homelab/apps/docker/pocket-id && docker compose stop`
3. Move the broken data aside. Don't delete it:
   `sudo mv /home/hughboi/data/pocket_id/data /home/hughboi/data/pocket_id/data.broken-$(date +%F)`
4. Copy the snapshot over and unpack it (from your Mac, or anything that can reach both):
   ```sh
   scp athena:backups/pocket-id/pocket-id-<time>.tar.gz dock-prod:/tmp/
   ssh dock-prod
   mkdir -p /home/hughboi/data/pocket_id/data
   tar -xzf /tmp/pocket-id-<time>.tar.gz -C /tmp
   cp -a /tmp/pocket-id-<time>/. /home/hughboi/data/pocket_id/data/
   sudo chown -R hughboi:hughboi /home/hughboi/data/pocket_id/data
   ```
   (Only `pocket-id.db` and `uploads/` come back. The `-wal`/`-shm` files are recreated, and the
   snapshot already contains everything that was in them.)
5. Start it with the usual deploy, which decrypts the same `ENCRYPTION_KEY`: Semaphore → `sops-deploy`,
   `service=pocket-id`, Limit `dock-prod`.
6. Check: `https://pocket.hughboi.cc` → log in with your passkey; Argo CD / Grafana "Log in via
   Pocket ID" works.

Anything changed in Pocket ID after that snapshot (a new client, a new passkey) has to be redone.

## Restore drill

Without touching the live instance: the daily check already unpacks the newest snapshot and opens
the database. For a full drill, run Pocket ID from a snapshot on Athena, on a port only (no Traefik,
no DNS change), with the same `.env` (`scripts/sops-run.sh pocket-id ...` on Athena), and check that
the admin UI lists your user and clients. Then stop it and delete it.
