# Semaphore (Currently running on Athena at 10.10.10.8)

**URL:** https://semaphore.hughboi.cc
**Docs:** https://docs.semaphoreui.com/

Web UI for running Ansible playbooks. Used to trigger automation tasks across the homelab without SSH-ing into machines manually — backups, updates, provisioning, maintenance, and the Docker deploys on merge (`sops-deploy`). Semaphore itself holds no schedules: scheduled jobs are started by the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`), which call the templates in `ansible/semaphore/templates.json`. Sign-in is Pocket ID.

By hand (first run, a fresh install): [MANUAL.md](MANUAL.md).

## Stack

Two containers:

| Container | Role |
|---|---|
| `semaphore` | Web UI + Ansible runner |
| `semaphore-mysql` | MySQL 8.4 — playbook definitions, task history, inventory |

## Network Layout

Semaphore runs on Athena, not dock-prod — Traefik (on dock-prod) can't discover it via
Docker labels across hosts, so it's routed via a static entry in Traefik's file provider
(`apps/docker/traefik/data/config.yaml`) pointing at `10.10.10.8:3001`, same pattern as
Gitea. See [6-docker/index.md](../../../docs/6-docker/index.md) for the full explanation.

- `semaphore` network: app and MySQL only — **not** `internal: true` (that setting blocks
  `ports:` publishing to the host, not just internet egress — see the Gitea compose file's
  comment for how we found this out)
- App publishes port `3001:3000` on the host (`3001` to avoid clashing with Gitea's `3000`
  on the same box)

## Volumes

| Host Path | Container Path | Purpose |
|---|---|---|
| `/home/hughboi/data/semaphore/inventory/` | `/inventory:ro` | Ansible inventory files |
| `/home/hughboi/data/semaphore/authorized-keys/` | `/authorized-keys:ro` | SSH keys for Ansible to use |
| `/home/hughboi/data/semaphore/config/` | `/etc/semaphore:rw` | Semaphore config and state |

## Key Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

| Variable | Purpose |
|---|---|
| `MYSQL_DATABASE` / `MYSQL_USER` / `MYSQL_PASSWORD` | MySQL connection |
| `SEMAPHORE_ADMIN_PASSWORD` | Admin account password |
| `SEMAPHORE_ADMIN_EMAIL` | Admin account email |
| `SEMAPHORE_ADMIN_NAME` | Admin display name |
| `SEMAPHORE_ACCESS_KEY_ENCRYPTION` | Key for encrypting stored SSH/vault passwords — **back this up** |
| `COMPOSE_UID` / `COMPOSE_GID` | Run as this user — **must be `1001:0`**, not the usual `1000:1000` Docker convention. The `semaphoreui/semaphore` image's built-in user is UID 1001 (`/etc/passwd` inside the image), and `/tmp/semaphore` is created at image-build time owned by that UID. Running as `1000:1000` gets a valid-but-wrong user that can't write there — `mkdir /tmp/semaphore/project_1: permission denied` at task-run time, not at container start. Named `COMPOSE_UID`, not `UID` — `UID` is a bash readonly built-in that `sops-run.sh` can't override to a value other than your real host UID (see `scripts/sops-run.sh`'s comments), so a service needing a *different* UID needs its own variable name. |

---

## Backups

The nightly `athena-dumps` job (`ansible/playbooks/backup/host-backups/`) takes a `mysqldump` of `semaphore-mysql`, encrypts it with age and pushes it to dock-prod, where restic picks it up. Athena itself is a VM backed up to PBS.
