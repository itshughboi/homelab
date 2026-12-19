---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# pocket-id-backup

Pocket ID is the single sign-on for everything (Talos UIs, Vaultwarden, Proxmox), and all of it lives in one SQLite file: your user, your passkeys, the OIDC clients and their secrets, the signing keys. Losing it means registering every passkey again and re-creating every client. This keeps a copy on Athena that's at most 15 minutes old, and proves every time that it can be restored. The copies are encrypted before they leave the auth VM, and Athena has no key to open them (since 2026-12-19, #798 H6).

| Where | What | When |
|---|---|---|
| the auth VM | `pocket-id-snapshot`: SQLite online backup (consistent while Pocket ID runs), integrity check, + `uploads/` → `pocket-id-<UTC time>.tar.gz.age` (age), test-restored (decrypt, integrity, users, OIDC clients) → Athena | every 15 min (`pocket-id-snapshot.timer`) |
| Athena | `/home/hughboi/backups/pocket-id/`: the snapshots | |
| Athena | `pocket-id-snapshot-check`: keep 2 days of every snapshot + 30 dailies, check the newest (checksum, really encrypted), fail if it's over 1 hour old | daily 06:30 |

The upload key on the auth VM (`~hughboi/.ssh/pocket-id-backup`) can only write into that one folder on Athena (`rrsync -wo` in Athena's `authorized_keys`: no shell, no reading, no forwarding). Until 2026-12 the snapshots came from dock-prod; its timer is kept off by the playbook, and its key line (`pocket-id-backup@dock-prod`) is still in Athena's `authorized_keys`, write-only into the same folder.

**Not a standby.** A second Pocket ID at another address can't serve your logins: passkeys are bound to `pocket.hughboi.cc`, and every app trusts exactly that issuer. Recovery means putting the data back behind the same name.

The database is useless without `ENCRYPTION_KEY`, which is in git: `apps/docker/pocket-id/.env.sops`.

**Who can open a snapshot:** two age keys. The auth VM's backup key (`~hughboi/.config/age/keys.txt` there, the one Vaultwarden's backups use, with copies in the vault and on paper) and the Mac's. Not Athena, and not the homelab key, which Athena holds. Snapshots from before 2026-12-19 are plain `.tar.gz` and leave with the normal pruning, the last one 30 days later.

## Run it

```sh
cd ansible
ansible-playbook playbooks/docker/pocket-id-backup/main.yaml
# with a stale-backup alert: make a check at healthchecks.io (period 15 min, grace 45 min) and
ansible-playbook playbooks/docker/pocket-id-backup/main.yaml -e pocket_id_snapshot_ping_url=https://hc-ping.com/<uuid>
```

It installs both sides, takes and ships one snapshot, runs the Athena check, and fails if either fails. Re-running is safe.

**Live since 2026-10-21.** First snapshot `pocket-id-20261021T0702Z.tar.gz` (252 KB; test restore: 1 user, 4 OIDC clients).

**Stale-backup alert:** healthchecks.io check *pocket-id-snapshot* (period 15 min, grace 45 min, notifications like the other checks). Every successful snapshot pings it; a failed one pings `/fail`. The ping URL is stored only on the auth VM in `/etc/pocket-id-snapshot.ping` (hughboi, 0600), not in git, since the repo is mirrored publicly and anyone with the URL could silence the alert. Re-runs without `-e pocket_id_snapshot_ping_url` keep the existing file. To change it, re-run with the new URL. To remove it, `sudo rm /etc/pocket-id-snapshot.ping`. The file on dock-prod did not move: if the alert is wanted, run the template once with the URL.

Verified at install: the upload key gets `rrsync error: SSH_ORIGINAL_COMMAND does not run rsync` for a shell and a protocol error for any read: it can only write into the backup folder.

Check by hand:

```sh
ssh athena 'ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "systemctl list-timers pocket-id-snapshot.timer; journalctl -u pocket-id-snapshot -n 5 -o cat"'
ssh athena 'ls -lt ~/backups/pocket-id | head; /usr/local/sbin/pocket-id-snapshot-check'
```

## Restore

Same steps whether the database is corrupted, deleted, or the auth VM is rebuilt. Everything goes through Athena, which reaches the auth VM with `ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16`.

1. Pick the snapshot (newest, or the last one before the problem started): `ssh athena 'ls -lt ~/backups/pocket-id | head'`
2. Stop Pocket ID on the auth VM: `cd ~/homelab/apps/docker/pocket-id && docker compose stop`
3. Move the broken data aside. Don't delete it: `sudo mv /home/hughboi/data/pocket_id/data /home/hughboi/data/pocket_id/data.broken-$(date +%F)`
4. Copy the snapshot from Athena to the auth VM, then unpack it there:
   ```sh
   ssh athena 'scp -i ~/.ssh/homelab-athena_id_ed25519 ~/backups/pocket-id/pocket-id-<time>.tar.gz.age hughboi@10.10.10.16:/tmp/'
   ssh -t athena 'ssh -t -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16'
   mkdir -p /home/hughboi/data/pocket_id/data
   age -d -i ~/.config/age/keys.txt /tmp/pocket-id-<time>.tar.gz.age | tar -xzf - -C /tmp
   cp -a /tmp/pocket-id-<time>/. /home/hughboi/data/pocket_id/data/
   sudo chown -R hughboi:hughboi /home/hughboi/data/pocket_id/data
   ```
   On an auth VM rebuilt from scratch, put the backup key back first (paper copy), or decrypt on the Mac with `age -d -i <the Mac's age key file>`. (Only `pocket-id.db` and `uploads/` come back. The `-wal`/`-shm` files are recreated, and the snapshot already contains everything that was in them.)
5. Start it with the usual deploy, which decrypts the same `ENCRYPTION_KEY`: Semaphore → `sops-deploy`, `service=pocket-id`, Limit `auth`.
6. Check: `https://pocket.hughboi.cc` → log in with your passkey; Argo CD / Grafana "Log in via Pocket ID" works.

Anything changed in Pocket ID after that snapshot (a new client, a new passkey) has to be redone.

## Restore drill

Without touching the live instance: every snapshot is already decrypted, unpacked and opened on the auth VM before it is shipped. For a full drill, decrypt a snapshot on the Mac, copy it to Athena and run Pocket ID from it there, on a port only (no Traefik, no DNS change), with the same `.env` (`scripts/sops-run.sh pocket-id ...` on Athena), and check that the admin UI lists your user and clients. Then stop it and delete it.
