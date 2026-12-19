---
tags: [area/docker, type/readme]
---

# Vaultwarden

The password vault, on the auth VM (`10.10.10.16`, since 2026-12; until then dock-prod): `https://vaultwarden.hughboi.cc`, through the edge's Traefik, admin page from the LAN and Tailscale only. Accounts by invitation only (`SIGNUPS_ALLOWED=false`); login is the master password plus a passkey or YubiKey, not Pocket ID. By hand (user how-tos, manual backup and restore, the age key): [MANUAL.md](MANUAL.md).

## Deploy and secrets

A merge that changes this folder deploys it (`docker/sops-deploy`, docs/6-docker/Deploy-On-Merge.md). Secrets are in `.env.sops`: `DOMAIN`, `ADMIN_TOKEN` (an argon2id hash, not the token itself) and the `SMTP_*` fields (Fastmail, STARTTLS on 587). Change one with `scripts/sops-set.sh` on Athena.

## Backups

1. **Encrypted archive, daily 08:00 Denver:** `vaultwarden-backup.timer` on the auth VM (installed by `ansible/playbooks/vaultwarden/backup.yaml`). A consistent SQLite copy plus `data/`, age-encrypted, **test-restored on every run**, kept 45 days, reported through `backup-report` (ntfy `/vaultwarden` on failure, repeated every 6 h).
2. **PBS,** the whole auth VM, daily (`daily-docker-hosts`, 04:30).
3. **Off the VM, on Athena:** each run uploads the encrypted archive and its checksum to `/home/hughboi/backups/vaultwarden` with a key that can only write there; Athena checks the newest daily at 09:30 (recent, checksum, really encrypted), keeps 90 days and reports as `vaultwarden-offsite`. Athena never holds the age key.

## Restore

Rules for any restore:

1. Stop the container before touching any files.
2. Run `PRAGMA integrity_check;` on the restored DB — if the result is anything other than `ok`, do not proceed.
3. Run `chown -R 1000:1000` on the data directory — the container will fail to write without correct ownership.
4. Remove `.wal` and `.shm` files when wiping a corrupted data directory — leaving them causes corruption.

From the daily archive, on the auth VM in `/home/hughboi/data/vaultwarden/backups/`. Its age key is `~/.config/age/keys.txt` on the auth VM (the timer test-restores with it); copies are in the vault itself and on paper, so an auth VM rebuilt from scratch needs one of those:

```sh
docker stop vaultwarden
```

```sh
mv /home/hughboi/data/vaultwarden/data /home/hughboi/data/vaultwarden/data.broken.$(date +%F)
```

```sh
age -d -i ~/.config/age/keys.txt vaultwarden-YYYY-MM-DD.tar.gz.age | tar -xzf - -C /home/hughboi/data/vaultwarden
```

```sh
chown -R 1000:1000 /home/hughboi/data/vaultwarden/data
```

```sh
docker start vaultwarden
```

From restic or an archive made before 2026-10-25: [MANUAL.md](MANUAL.md#restore).

## Admin panel

`https://vaultwarden.hughboi.cc/admin`, with the password whose hash is `ADMIN_TOKEN`. A new password: `docker exec -it vaultwarden /vaultwarden hash`, then put the hash in `.env.sops` (every `$` doubled to `$$`) and merge.

## Gotchas

- Recovery codes (Settings → Security → Two-step login) live in at least three places: the safe, an encrypted file on TrueNAS, iCloud Keychain.
- Passkey-only login (no master password) is a Bitwarden feature; Vaultwarden 1.37 doesn't have it.
- `ansible/playbooks/vaultwarden/db-vacuum.yaml` (SQLite `VACUUM`, from Semaphore) is not scheduled yet.
- SQLite stays a host file under `/home/hughboi/data/vaultwarden/data` so restic and the timer can read it.

History: [Pocket ID login, tried and removed](../../../docs/history/2026-10-21-vaultwarden-sso-tried.md), [backup options not taken](../../../docs/history/2026-10-25-vaultwarden-backup-options.md), [the retired n8n backups](../../../docs/history/2026-10-25-vaultwarden-n8n-backups-retired.md).
