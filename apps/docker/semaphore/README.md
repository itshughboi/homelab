---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# Semaphore (Currently running on Athena at 10.10.10.8)

**URL:** https://semaphore.hughboi.cc **Docs:** https://docs.semaphoreui.com/

Web UI for running Ansible playbooks. Used to trigger automation tasks across the homelab without SSH-ing into machines manually — backups, updates, provisioning, maintenance, and the Docker deploys on merge (`sops-deploy`). Semaphore itself holds no schedules: scheduled jobs are started by the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`), which call the templates in `ansible/semaphore/templates.json`. Pocket ID comes first (the edge's `pocket-login`, group `admin`), then Semaphore's own login; API tokens skip Pocket ID for `/api/project/` only.

By hand (first run, a fresh install): [MANUAL.md](MANUAL.md).

## Stack

Two containers:

| Container | Role |
|---|---|
| `semaphore` | Web UI + Ansible runner |
| `semaphore-mysql` | MySQL 8.4 — playbook definitions, task history, inventory |

## Network Layout

- **Way in:** https://semaphore.hughboi.cc, through the edge Traefik (`apps/docker/edge/dynamic/routes.yaml` → `10.10.10.8:3001`). The scripts (`scripts/semaphore-run.sh`, `semaphore-templates.sh`, `semaphore-export.sh`) use that name too, so the API token only travels over HTTPS.
- **Published on Athena's own addresses only:** `10.10.10.8:3001` (for the edge; the published-ports firewall lets only the edge in) and `127.0.0.1:3001` (merge-watch and scheduled-jobs on Athena). 3001 because Gitea has 3000 on the same host.
- `semaphore` network: app and MySQL only. Not `internal: true` (that blocks `ports:` publishing too).

## Host keys

Ansible checks every host's SSH key against `ansible/known_hosts` (mounted as the system-wide known_hosts; `ANSIBLE_HOST_KEY_CHECKING=true`). A host that answers with a different key is refused instead of trusted. After a host is rebuilt (new key), or for a new host: `scripts/known-hosts.sh` on the Mac, commit, merge; Athena's checkout follows main.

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
