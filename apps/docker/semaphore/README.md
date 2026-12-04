# Semaphore (Currently running on Athena at 10.10.10.8)

**URL:** https://semaphore.hughboi.cc
**Docs:** https://docs.semaphoreui.com/

Web UI for running Ansible playbooks. Used to trigger automation tasks across the homelab without SSH-ing into machines manually — backups, updates, provisioning, maintenance, and the Docker deploys on merge (`sops-deploy`). Semaphore itself holds no schedules: scheduled jobs are started by `.gitea/workflows/scheduled.yaml`, which calls the templates in `ansible/semaphore/templates.json`. Sign-in is Pocket ID.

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

## Installation
1. On Athena, from the repo root: `git pull`, then `scripts/sops-run.sh semaphore up -d`. This stack is never deployed on merge, because Semaphore would restart under its own deploy task (`apps/docker/deploy-targets.txt`).
2. Create user // probably need to do it from the container
```
semaphore user add --admin --login hughboi --name hughboi --email info@hughboi.cc --passwo
rd CHANGEME
```

3. Add templates. Today the templates are a file in git, `ansible/semaphore/templates.json`: `scripts/semaphore-templates.sh --apply` creates and updates them. The list below is the original plan.
    - Update
        - apt upgrade & restart
    - Maintenance
        - Check diskspace and send notification if running low
        - Provision VM's
    - Installation
        - Install docker
        - apt update
    - Configuration
        - ssh-copy
    - Deployment
4. Do the following
- Define an inventory (list of IP -> Hosts)
- Secure Authentication
- Create Playbooks
- Git

5. Add SSH Key in keystore
6. Create Inventory and use DNS or IP
7. Create repository
- Point this to my Git Repository
- Access Key is only used if I ned to do ssh rather than HTTPS or if it's private repo
8. Add environment
- For now just put in {}

## Backups

The nightly `athena-dumps` job (`ansible/playbooks/backup/host-backups/`) takes a `mysqldump` of `semaphore-mysql`, encrypts it with age and pushes it to dock-prod, where restic picks it up. Athena itself is a VM backed up to PBS.
