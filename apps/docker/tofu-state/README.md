---
tags: [area/docker, type/readme]
---

# tofu-state

The database that holds OpenTofu's state for the `opentofu/` folders (`vms`, `talos`, `pbs`, and whatever comes next). One Postgres database (`tofu_state`), one schema per folder, on Athena. `opentofu/bootstrap` (Athena's own VM) is the exception: its state stays in git, because Athena can't be rebuilt from a database that runs on Athena.

Why a database instead of the encrypted copy in git: one copy instead of one per machine, a lock so two runs can't write at once, and nothing to commit after an apply.

## What it holds, and who can read it

- **Only ciphertext.** OpenTofu encrypts the state (AES-GCM, with the key `state_passphrase` from `opentofu/backend.sops.yaml`) before it writes it here. A copy of this database, or of its dumps, is useless without that key.
- **No LAN port.** Postgres listens on Athena's loopback (`127.0.0.1:5432`) and on the Docker network `tofu-state`. Three ways in:
  - `tofu` on Athena itself: `localhost:5432`.
  - `scripts/tofu.sh` on the Mac: an SSH tunnel to Athena's loopback, opened and closed by the script.
  - Semaphore: joins the `tofu-state` network and connects to `tofu-state:5432`.
- **Login:** user `tofu`, a random password made by `scripts/tofu-state-secrets.sh`. It's in two SOPS files: `.env.sops` here (for the container; Athena's key) and `opentofu/backend.sops.yaml` (for whoever runs `tofu`; Athena and Mac keys).
- No TLS on the connection: it never leaves Athena (loopback, a Docker network, or inside the SSH tunnel), and what it carries is already encrypted.

## Deploy

On merge, like any `sops` service (`apps/docker/deploy-targets.txt`). The first deploy creates the empty database; each folder's schema appears when that folder's state is moved here.

## Backup and restore

`athena-dumps` (23:15 Denver, `ansible/playbooks/backup/host-backups`) takes a `pg_dump -Fc`, checks that it reads back, age-encrypts it and ships it to dock-prod with Gitea's and Semaphore's dumps; restic takes it to TrueNAS from there. It reports as backup `tofu-state`.

Restore, on Athena, from a dump decrypted with the homelab or Mac age key:

```
docker exec -i tofu-state pg_restore -U tofu -d tofu_state --clean --if-exists < tofu-state.pgdump
```

Then run a plan in each folder: it should say "No changes".

## Rotate the password

Not the passphrase: `state_passphrase` is the encryption key of every state, and changing it needs OpenTofu's key rotation (the old key as a fallback for one apply per folder). The password:

1. On Athena, set a new one in Postgres: `docker exec -it tofu-state psql -U tofu -d tofu_state -c '\password tofu'` (it asks twice, hidden).
2. Still on Athena, the same value into both files: `scripts/sops-set.sh tofu-state POSTGRES_PASSWORD`, and `sops opentofu/backend.sops.yaml` to change `pg_password`.
3. Commit both, merge, then `scripts/secret-rotation.sh done tofu-state-db`.
