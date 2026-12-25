---
tags: [area/ci, type/readme]
---

# Scripts

Every script the homelab is run with lives in this folder and is listed in the index below. CI fails if a script here is missing from the index (`ci/scripts-index.sh`), so the index cannot go stale. A script that was written for one occasion is deleted after it ran; it does not stay here.

Scripts that belong to one thing and sit next to it are listed at the end.

## Index

The third column says what a script can change. "with `--apply`" means: without it, the script only looks and prints what it would do.

### Secrets (SOPS + age)

| Script | What it is for | Changes |
|---|---|---|
| `age-setup.sh` | One-time per machine: make an age key and wire it into `.sops.yaml` | the Mac's key file |
| `sops-new.sh` | Create a service's `.env.sops` from values typed at hidden prompts | a file in git |
| `sops-set.sh` | Set or replace one key in an existing `.env.sops` (on Athena) | a file in git |
| `sops-migrate.sh` | Encrypt an existing plaintext `.env` into `.env.sops` | a file in git |
| `sops-run.sh` | Start a Docker service with its secrets decrypted in memory | starts containers |
| `sops-check.sh` | Which Docker services still have no `.env.sops` | nothing |
| `check-root-password.sh` | Does a password match root on the Proxmox hosts and the installer hash | nothing |
| `check-hash-leaks.py` | Is one of my passwords sitting in git history as a hash | nothing |
| `install-hooks.sh` | One-time per clone: turn on the repo's git hooks | the clone's git config |

### UniFi (files in `network/unifi/`)

| Script | What it is for | Changes |
|---|---|---|
| `unifi-login.sh` | Shared login for the scripts below (sourced, not run): read-only to look, admin to apply | nothing |
| `unifi-firewall.sh` | Firewall zones and policies vs `firewall.yaml`: export, diff, apply, delete-policy (one that is not in the file) | UniFi, with `apply --apply` or `delete-policy <name> --apply` |
| `unifi-networks.sh` | Networks (VLAN, subnet, mDNS, isolation) vs `networks.tsv` | UniFi, with `--apply` |
| `unifi-dhcp.sh` | DHCP pools and DNS per network vs `dhcp.tsv`; three unused features off | UniFi, with `--apply` |
| `unifi-wifi.sh` | Wi-Fi networks vs `wifi.tsv` | UniFi, with `--apply` |
| `unifi-telemetry.sh` | UniFi's analytics and crash reporting off, from `telemetry.tsv`; `find` lists the settings that look like reporting | UniFi, with `--apply` |
| `unifi-clients.sh` | Client names, fixed addresses and forgotten devices vs `clients.tsv` | UniFi, with `--apply` |
| `unifi-portforwards.sh` | Port forwards and UPnP on the gateway vs `network/unifi/port-forwards.tsv` (none): reads only, hourly in the drift check | nothing |
| `unifi-ports.sh` | One-off: gateway ports 2 and 3 onto Management, mDNS off on OOB | UniFi, with `--apply` |
| `unifi-speedtest.sh` | The schedule of the gateway's automatic speed test | UniFi (one setting) |
| `ntfy-alert-url.py` | Print the percent-encoded ntfy URLs for Alertmanager from the readable title and text templates (`--decode URL` for the reverse) | nothing |
| `unifi-audit.sh` | Read-only dump of the whole UniFi site for a review | nothing |

### Tailscale (files in `network/tailscale/`)

| Script | What it is for | Changes |
|---|---|---|
| `tailscale-policy.sh` | Access policy vs `policy.hujson`: validate, diff, apply, export | the tailnet, with `--apply` |
| `dns-records.sh` | Static DNS records of `hughboi.cc` vs `network/dns/hughboi.cc.tsv`: diff, apply (signed update), export. Runs on Athena | the BIND zone, with `--apply` |
| `tailscale-dns.sh` | DNS settings vs `dns.json`: diff, apply, export | the tailnet, with `--apply` |
| `tailscale-devices.sh` | Device tags, key expiry and routes vs `devices.tsv` | the tailnet, with `--apply NAME` |
| `tailscale-readonly-secret.sh` | Store the read-only client (drift check, CI) in SOPS | a file in git |
| `tailscale-apply-secret.sh` | Store the write client the pipeline applies with in SOPS | a file in git |
| `unifi-poller-secret.sh` | Store the view-only UniFi login unpoller uses in SOPS (`network/unifi/poller-secrets.sops.yaml`) | a file in git |
| `unifi-apply-secret.sh` | Store the UniFi admin login the pipeline applies with in SOPS (`network/unifi/apply-secrets.sops.yaml`) | a file in git |
| `proxmox-secrets.sh` | Store the Proxmox baseline secrets (Cloudflare token for the host certificates, Discord webhook, Pocket ID API key) in `ansible/playbooks/proxmox/baseline-secrets.sops.yaml`, read from pve-srv-1 and the keychain | a file in git |
| `secret-rotation.sh` | Secret rotation schedule from `docs/5-security/rotation.tsv`: list what is due, mark one replaced (`done NAME`), metrics for the drift check (automatic ones take their date from Athena's `/var/lib/homelab/rotated.tsv`) | the file, with `done` |

### Proxmox and logins

| Script | What it is for | Changes |
|---|---|---|
| `pbs-host-key.sh` | PBS encryption keys for the Proxmox hosts' config backups, into SOPS (create-only) | a file in git, with `--apply` |
| `key-copies.sh` | The keys that decrypt the lab's data (PBS keys, TrueNAS dataset keys) for Vaultwarden and paper: show (owner, in a terminal), `--print`, `--check` a saved copy | nothing |
| `pve-monitor-token.sh` | Read-only Proxmox tokens for the exporter on dock-prod, into SOPS | Proxmox and a file in git, with `--apply` |
| `pve-backup-jobs.sh` | Proxmox backup jobs vs `proxmox/backup-jobs.json`: diff, apply, export. Applied on merge by `ansible/playbooks/proxmox/jobs-apply` (runs it on the host with `LOCAL=1`) | Proxmox, with `--apply` |
| `pbs-jobs.sh` | PBS's own schedule (how long backups are kept, verify, garbage collection) vs `proxmox/pbs-jobs.json`: diff, apply, export. Applied on merge by `ansible/playbooks/proxmox/jobs-apply` | PBS, with `--apply` |
| `truenas-apps.sh` | TrueNAS custom apps vs `storage/truenas/apps/<app>/compose.yaml` (secrets filled from SOPS): diff, apply, and `copy-in` to move an app's data from another host into its dataset (over SSH, TrueNAS's own API) | TrueNAS, with `--apply` / `copy-in` |
| `truenas-users.sh` | TrueNAS service users vs `storage/truenas/users.tsv`: creates a missing user with its group (fixed number, no password, no SMB, no shell), never deletes one; for one that exists, `--apply` only turns off a password and SMB; `rename OLD NEW` gives a user and its group a new name, same number (over SSH, TrueNAS's own API) | TrueNAS, with `--apply` |
| `truenas-datasets.sh` | TrueNAS datasets vs `storage/truenas/datasets.tsv`: creates missing ones (encryption, owner and access entries of the top folder), never deletes; `reown` gives the files already in one dataset the file's owner; `rename OLD NEW` renames a dataset in place (data, key and snapshots stay; lists the shares and snapshot tasks that name it); `export` prints the live datasets in the file's format; `keys` saves the key of every encryption root (the pool's top dataset too) with SOPS (over SSH, TrueNAS's own API; 64-character hex keys only); `encryption` lists every dataset with what encrypts it, or NOT ENCRYPTED | TrueNAS, with `--apply` |
| `truenas-snapshots.sh` | TrueNAS periodic snapshot tasks vs `storage/truenas/snapshots.tsv`: diff, apply (creates and updates, never deletes), export (adopt a task made by hand) | TrueNAS, with `--apply` |
| `truenas-settings.sh` | TrueNAS system settings vs `storage/truenas/settings.tsv` (usage statistics and crash reports off): diff, apply; a key the running version lacks is reported and skipped (over SSH, TrueNAS's own API) | TrueNAS, with `--apply` |
| `truenas-nfs.sh` | TrueNAS's NFS shares vs `storage/truenas/nfs-shares.tsv`: which hosts may mount each share and who its clients act as; diff, apply, export (over SSH, TrueNAS's own API) | TrueNAS, with `--apply` |
| `truenas-smb.sh` | TrueNAS's SMB shares made from git (`storage/truenas/smb-shares.tsv`): shows what is missing, `--apply` creates it (create-only); `rename OLD NEW` renames a share and points it at the file's path for NEW |
| `pve-tofu-token.sh` | Proxmox tokens for OpenTofu on pve-srv-1 (`vms`, `pbs`, and the read-only `vms-plan`), into SOPS | Proxmox and a file in git, with `--apply` |
| `tofu-state-secrets.sh` | The password of OpenTofu's state database and the state encryption key, made at random, into SOPS (once) | Two files in git |
| `tofu.sh` | OpenTofu for `opentofu/bootstrap`, `vms`, `talos` or `pbs`: the state's secrets and the Proxmox token from SOPS (read-only for plans), an SSH tunnel to the state database on Athena, `tofu fmt`, a plan with a short summary of what changes, and the apply of that exact plan after a yes; `drift` for the hourly check; non-interactive apply for Semaphore | The VMs, with `apply` |
| `pocket-id-client.sh` | Create or reuse a Pocket ID client for a Docker service, into its `.env.sops` | Pocket ID and a file in git |
| `pocket-id-logos.sh` | Give each Pocket ID client its app's logo (from the dashboard-icons set); shows the plan first | Pocket ID, with `--apply` |
| `homepage-secret.sh` | Set one login value (API key, token) in the Talos Homepage's secret, from a hidden prompt or a pipe | a file in git |

### Pipeline and checks

| Script | What it is for | Changes |
|---|---|---|
| `deploy-on-merge.sh` | Run by CI after a merge: deploy the changed Docker services through Semaphore | starts Semaphore tasks |
| `apply-on-merge.sh` | Run by CI after a merge: apply a changed Tailscale policy or DNS file, or changed DNS records (`network/dns/hughboi.cc.tsv`), through Semaphore | starts Semaphore tasks |
| `merge-watch.sh` | Every minute on Athena: when main moved and CI passed, run `deploy-on-merge.sh` and `apply-on-merge.sh` for the new commits (plan only until switched to live); replaces CI's deploy jobs so CI holds no Semaphore token | starts Semaphore tasks (live) |
| `merge-watch-token.sh` | Store the Semaphore token `merge-watch.sh` uses in `ansible/semaphore/merge-watch.sops.yaml` (hidden prompt) | a file in git |
| `gitea-read-token.sh` | Make the read-only Gitea token `merge-watch.sh` reads CI's result with (on Athena, straight into `ansible/semaphore/gitea-read.sops.yaml`) | a token in Gitea, a file in git |
| `gitea-registry-logins.sh` | Make the read-only registry logins of the CI runner, setbook and liftr (on Athena, straight into their SOPS files) | one token in Gitea and one file in git per client |
| `config-drift.sh` | Hourly on Athena: does live configuration still match git | nothing |
| `ansible-drift.sh` | Nightly on Athena: do the hosts still match their playbooks? Runs the Semaphore template `ansible-drift` (`--check --diff`, never applied) and writes each host's result as `homelab_config_drift{check="ansible-<host>"}` for the ConfigDrift alerts | nothing (`--metrics FILE` writes the metrics) |
| `root-tfa.sh` | Does `root@pam` still have TOTP and recovery keys on Proxmox and PBS (read-only; part of the hourly drift check) | nothing |
| `schedules.sh` | Everything that runs on a timer, in one table: Gitea workflows, systemd timers and cron on the hosts, Proxmox and PBS jobs, Kubernetes CronJobs | nothing (`--write` updates `docs/Schedules.md`) |
| `alerts-doc.py` | One runbook page for every alert, from the rule files (summary, description, the comment above the rule): `docs/runbooks/alerts.md`. `--check` (CI) fails when an alert has no `runbook_url` or the page is stale; `--add-urls` gives new alerts their link | nothing (`--write` updates `docs/runbooks/alerts.md`; `--add-urls` edits the rule files) |
| `ci/compose-check.sh` | Run by CI: `docker compose config` on every Docker service | nothing |
| `ci/js-check.sh` | Run by CI: the browser JavaScript we serve (Homepage's custom.js) parses and uses no undefined name (ESLint, pinned, those two checks only) | nothing |
| `ci/scripts-index.sh` | Run by CI: every script here is listed in this table | nothing |
| `ci/notify-deploy.sh` | Run by merge-watch on Athena after a deploy or config apply on main succeeded: ntfy topic `ci` says it is live (every deploy, whoever merged) | nothing |
| `ci/docs-check.sh` | Run by CI: links and repo paths in changed Markdown exist, no history sections in READMEs, no hard-wrapped paragraphs, no doc names a deleted path (`docs/Writing-Docs.md`); `--all` reports the whole repo | nothing |
| `docs-staleness.sh` | READMEs whose folder changed since the README did, worst first (monthly to ntfy from `scheduled.yaml`) | nothing |
| `ci/playbooks-index.sh` | Run by CI: every playbook under `ansible/playbooks/` has a row in its index (`ansible/playbooks/README.md`), and every row exists | nothing |
| `public-export.sh` | Builds and checks the public copy of this repo (github.com/itshughboi/homelab) through `public/allowlist.txt`; refuses on secrets, key material or anything in `public/forbidden.txt`. Every 6 hours by `.gitea/workflows/public-mirror.yaml`, on every PR by CI (`public-copy`); by hand to see what would be public | nothing (writes a folder you name) |

### Semaphore

| Script | What it is for | Changes |
|---|---|---|
| `semaphore-export.sh` | Read-only look at Semaphore's templates, schedules, inventories and variable names (never values) | nothing |
| `semaphore-templates.sh` | Semaphore's task templates vs `ansible/semaphore/templates.json`: compare, apply, export | Semaphore, with `--apply` |
| `known-hosts.sh` | The SSH host keys Semaphore's Ansible trusts: scans every inventory host into `ansible/known_hosts` (after a host is rebuilt or added; read the diff) | the file, you commit it |
| `lab-ca.sh` | Makes the lab CA once: the certificate (ansible/files/lab-ca.crt) and its key, encrypted (ansible/lab-ca.sops.yaml) | the two files, you commit them |
| `alertmanager-peer-cert.sh` | Makes or renews the Talos Alertmanager's certificate for the gossip with the central one (lab CA, one year), as an encrypted Secret | `apps/kubernetes/talos/platform/alertmanager-gossip-tls.sops.yaml`, you commit it |
| `semaphore-run.sh` | Start one Semaphore template by name, wait, fail if it fails (used by `scheduled-jobs.sh`) | whatever that template does |
| `setbook-audio-token.sh` | A new token between setbook and its audio worker, piped straight into both SOPS files | the two files, you commit them |
| `liftr-mealie-token.sh` | Puts Mealie's API token into Liftr's encrypted secret (hidden prompt or stdin), for the Mealie link | `liftr-env.sops.yaml`, you commit it |
| `scheduled-jobs.sh` | Start the templates of one cadence (weekly, monthly, quarterly) from `ansible/semaphore/scheduled-jobs.tsv`, or one by name; run by the timers on Athena (`ansible/playbooks/ubuntu/scheduled-jobs`), ntfy on a failure | whatever those templates do |

### Gitea

| Script | What it is for | Changes |
|---|---|---|
| `gitea-lib.sh` | Shared token and API helper for the scripts below (sourced, not run) | nothing |
| `gitea-issue.sh` | Create, comment on or close an issue from a file or stdin | Gitea issues |
| `gitea-labels.sh` | Labels as code: compare or apply `.gitea/labels.tsv`, delete labels not in it (`--prune`, asks first), export every issue with its labels, add labels to issues from a file | Gitea labels |
| `gitea-webhooks.sh` | Webhooks as code: compare or apply `.gitea/webhooks.tsv` (today the push webhook that tells Argo CD about every push to main) | Gitea, with `--apply` |
| `gitea-export.sh` | Read-only snapshot of issues, pull requests and repo settings for a review | nothing |
| `github-mirror-token.sh` | Swap a new GitHub token into every push mirror to GitHub (yearly rotation; make before break); `--list` shows the mirrors and their last sync | Gitea push mirrors |
| `ntfy-senders.sh` | The ntfy senders' users and tokens (`apps/docker/ntfy/senders.tsv`): make, rotate, check; writes the SOPS copies and the `NTFY_TOKEN` Actions secret | files in git, one Gitea secret |
| `gitea-actions-secret.sh` | Set one Actions secret from stdin or a hidden prompt | one Gitea secret |

### Hosts and dashboards

| Script | What it is for | Changes |
|---|---|---|
| `host/disk-usage-report.sh` | Runs on dock-prod: logs what is using disk space, for Loki | a log file on the host |
| `host/install-disk-usage-report.sh` | Installs that report as an hourly systemd timer on the host (and removes its old cron job) | a systemd timer on the host |
| `k8s-dashboards-export.py` | Export the Kubernetes dashboards of the chart as JSON for the central Grafana | files in git |
| `learn-db.sh` | A throwaway copy of Gitea, Paperless, Immich, RomM or Semaphore on the Mac, restored from last night's dump, to learn SQL in DBeaver; `list`, `<name>`, `stop <name>` | Docker containers on the Mac (127.0.0.1 only) |

### Kept next to what they belong to

| Where | What |
|---|---|
| `talos/lab/scripts/` | Building and checking the Talos cluster (bootstrap, verify, upgrades) |
| `apps/kubernetes/talos/*.sh` | Cluster-side helpers: deploy Argo CD, tokens and secrets for apps on Talos (`deploy.sh`, `apps.sh`, `pbs-token.sh`, `pve-token.sh`, `secret.sh`, `sso-clients.sh`, `restore-drill.sh`) |
| `bootstrap/` | Unattended Proxmox installs (answer server, root password hash) |
| `apps/kubernetes/talos/apps/romm/import.py` | Add games and BIOS from a drive on the Mac to the RomM library on TrueNAS: only what it doesn't have yet, dry run first |
| `ansible/playbooks/` | Everything that configures a host over SSH is a playbook, not a script: [ansible/playbooks/README.md](../ansible/playbooks/README.md) |

Not in git on purpose: `talos/lab/rendered/` is a scratch folder for output and throwaway helpers.

---

## The SOPS scripts in detail

Secrets management tooling for the Docker stack. All scripts use [SOPS](https://github.com/getsops/sops) with [age](https://github.com/FiloSottile/age) encryption to store `.env` secrets safely in Git.

---

## Why SOPS + age

Docker Compose services need `.env` files with real credentials. These can't be committed to Git in plaintext. SOPS encrypts the values (not the keys) with your age public key — the encrypted `.env.sops` file is safe to commit; only someone with the private key can decrypt it.

---

## Scripts

### `sops-new.sh` — a new service's secrets, from any machine

`scripts/sops-new.sh <service> KEY [KEY...]` prompts for each value (hidden) and writes
`apps/docker/<service>/.env.sops`. It only needs the public keys in `.sops.yaml`, so it works on a
laptop with no Athena key. It refuses if `.env.sops` already exists: changing one means decrypting it,
which happens on Athena (`sops apps/docker/<service>/.env.sops`).

### `sops-set.sh` — change one secret in an existing `.env.sops` (on Athena)

`scripts/sops-set.sh <service> KEY` takes the value from stdin or a hidden prompt and sets it in
`apps/docker/<service>/.env.sops` (adds or replaces; other keys untouched). Needs the private key, so
for `apps/docker/` it runs on Athena. Example wrapper, run from the Mac:
`apps/docker/vaultwarden/sso-secret.sh`.

### `check-root-password.sh` — does a password match root on the Proxmox hosts?

Hidden popup; each host compares it with its own stored hash over SSH, and the install hash
(`bootstrap/answers/root-password-hash.age`) is checked with your age key. Prints only `matches` /
`does NOT match`. Runbook: [docs/2-proxmox/pve/Root-Password.md](../docs/2-proxmox/pve/Root-Password.md).

### `check-hash-leaks.py` — is a password of mine in git history?

`scripts/check-hash-leaks.py [repo]` lists every password hash ever committed (all branches, all
commits, deleted files included), asks for a password in a hidden macOS popup (hidden prompt
elsewhere) and says which hashes it matches. `--list` only lists. Details and what to do on a
match: [docs/5-security/Hash-Leak-Check.md](../docs/5-security/Hash-Leak-Check.md).

### `deploy-on-merge.sh` — run by CI, not by hand

CI's deploy-docker job (`.gitea/workflows/ci.yaml`, after all checks passed) runs it on every merge to `main` that touches `apps/docker/` or `docs/` (the docs site): it maps
the changed services to their hosts with `apps/docker/deploy-targets.txt` and starts the Semaphore
deploys (`sops-deploy`, or `bind9-deploy` for BIND). `--plan` shows what it would do without starting anything. See
[docs/6-docker/Deploy-On-Merge.md](../docs/6-docker/Deploy-On-Merge.md).

### `install-hooks.sh` — one-time setup per clone

Points `core.hooksPath` at the committed `.githooks/` directory so you get the repo's
git hooks. Run once after cloning:

```bash
./scripts/install-hooks.sh
```

Installs a **pre-commit** hook that runs `gitleaks` against your staged changes and
blocks the commit if it finds a secret — the real prevention (CI's gitleaks is
post-push, i.e. after the secret has already left your machine). Requires `gitleaks`
on `PATH`; without it the hook warns and lets commits through (CI is the backstop).
Bypass a false positive with `git commit --no-verify`, but prefer a narrow rule in
`.gitleaks.toml`.

### `age-setup.sh` — one-time setup per machine

Run this once on any machine that needs to encrypt or decrypt secrets:

```bash
./scripts/age-setup.sh
```

What it does:
1. Generates an age keypair at `~/.config/sops/age/keys.txt`
2. Patches `.sops.yaml` in the repo root with your public key, but only where the file still holds `AGE_PUBLIC_KEY_PLACEHOLDER`. It no longer does (it lists the real keys), so on a new machine add the public key to `.sops.yaml` by hand
3. Reminds you to back up the private key to Vaultwarden

**Run this first.** All other scripts depend on the key being in place.

---

### `sops-migrate.sh` — encrypt a service's `.env`

Encrypts a live `.env` file into a `.env.sops` file that's safe to commit:

```bash
./scripts/sops-migrate.sh <service>

# Examples:
./scripts/sops-migrate.sh vaultwarden
./scripts/sops-migrate.sh immich/home
```

What it does:
1. Reads `apps/docker/<service>/.env` (must exist on this machine with real values)
2. Strips inline comments from values (avoids encrypting them as part of the value)
3. Encrypts with SOPS → writes `apps/docker/<service>/.env.sops`
4. Verifies the result decrypts cleanly
5. Checks key coverage against `.env.example` and warns about any missing keys

**Prerequisite:** `.env` must exist and be populated. Copy from `.env.example` and fill in values first.

---

### Editing an existing secret (already-encrypted `.env.sops`)

Don't manually decrypt-edit-re-encrypt — `sops` has a built-in edit mode that does it in one
step, with no intermediate plaintext file ever touching disk:

```bash
sops apps/docker/<service>/.env.sops
```

This opens the decrypted contents in `$EDITOR` (a temp file, not the real `.env`), and
re-encrypts automatically on save/exit. If `$EDITOR` isn't set, `sops` falls back to `vi`. Only
works on a machine with the private age key available (e.g. Athena).

To just view a decrypted value without editing:

```bash
sops --decrypt apps/docker/<service>/.env.sops
```

---

### `sops-run.sh` — start a service with secrets injected

Decrypts `.env.sops` in memory and runs Docker Compose without writing plaintext to disk:

```bash
./scripts/sops-run.sh <service> [docker compose args...]

# Examples:
./scripts/sops-run.sh vaultwarden up -d
./scripts/sops-run.sh vaultwarden down
./scripts/sops-run.sh vaultwarden pull
./scripts/sops-run.sh vaultwarden config    # dry-run: print resolved compose file
./scripts/sops-run.sh immich/home up -d
```

Falls back to plain `docker compose` if no `.env.sops` exists (for services with no secrets).

---

### `sops-check.sh` — audit migration status

Shows which services have been migrated to SOPS and which haven't:

```bash
./scripts/sops-check.sh
```

Output:
```
SOPS Migration Status  (12 / 15 migrated)
═══════════════════════════════════════════

Encrypted (.env.sops exists):
  ✓  vaultwarden
  ✓  gitea
  ⚠  paperless-ngx  (missing keys: PAPERLESS_SECRET_KEY)
  ...

Not yet migrated (.env.sops missing):
  ✗  some-service
  ...
```

Run this after a rebuild to see what still needs to be set up.

---

### setbook-audio-token.sh

`scripts/setbook-audio-token.sh` (on the Mac) makes a random `AUDIOLAB_TOKEN` and writes it, encrypted, to `apps/docker/audiolab/.env.sops` and into setbook's secret on Talos. Nothing is printed. Commit both and merge: Argo CD restarts setbook, and the deploy restarts the worker.

## First-time setup on a new machine

```bash
# 1. Generate your age key
./scripts/age-setup.sh

# 2. Restore your private key from Vaultwarden into:
#    ~/.config/sops/age/keys.txt
#    (the file age-setup.sh just created will be overwritten with the real key)

# 3. Verify you can decrypt
./scripts/sops-run.sh vaultwarden config
```

If you're setting up a completely fresh machine (no existing key in Vaultwarden), just run `age-setup.sh` — it generates a new key and gives you the backup reminder.

---

## Full workflow for a new service

```bash
# 1. Create the .env file with real values
cp apps/docker/myservice/.env.example apps/docker/myservice/.env
$EDITOR apps/docker/myservice/.env

# 2. Encrypt it
./scripts/sops-migrate.sh myservice

# 3. Test decryption
./scripts/sops-run.sh myservice config

# 4. Commit the encrypted file (NOT the plaintext .env)
git add apps/docker/myservice/.env.sops
git commit -m "chore: encrypt myservice secrets"

# 5. Delete the plaintext .env (it's no longer needed for deployments)
rm apps/docker/myservice/.env
```

---

## Key management

| File | Location | Commit to Git? |
|------|----------|----------------|
| age public key | `.sops.yaml` (in repo) | Yes |
| age private key (for running scripts by hand) | `~/.config/sops/age/keys.txt` | **Never** |
| age private key (for Semaphore's `sops-deploy` playbook) | `/etc/sops/age/keys.txt` — a separate copy, see below | **Never** |
| Backup of private key | Vaultwarden secure note | Stored in Vaultwarden |
| `.env.sops` files | `apps/docker/<service>/` | Yes |
| `.env` files (plaintext) | `apps/docker/<service>/` | **Never** (in `.gitignore`) |

If the private key is ever lost, the `.env.sops` files become permanently unreadable — there is no recovery path. Keep the Vaultwarden backup current.

**Why the key exists in two places on Athena:** `~/.config` lives under `$HOME`, which is
`chmod 750` — Semaphore's container runs as a different UID (image-specific, not your host
user) and can't traverse into `$HOME` at all, regardless of the key file's own permissions.
`/etc/sops/age/` is world-traversable (`755`) with the key itself still restricted (`640`,
`hughboi:root`). **Not kept in sync automatically** — if you rotate the key, update both copies.
See "Deploying from Semaphore" in [docs/8-gitops/sops-secrets.md](../docs/8-gitops/sops-secrets.md).

### liftr-mealie-token.sh

`scripts/liftr-mealie-token.sh` (on the Mac) reads Mealie's API token from a hidden prompt or stdin and sets `MEALIE_TOKEN` in `apps/kubernetes/talos/apps/liftr/liftr-env.sops.yaml`, keeping the other keys; running it again replaces the token. Nothing is printed and the token is never on a command line. The token is made in Mealie (profile, API Tokens). Commit the file and merge: Argo CD applies it and Reloader restarts Liftr.

### `unifi-firewall.sh` — the UniFi firewall as a file in git

`scripts/unifi-firewall.sh export` rewrites `network/unifi/firewall.yaml` from the live controller; `scripts/unifi-firewall.sh diff` shows where the controller and the file disagree (exit code 1 on drift). Read-only on the controller. Details: `network/unifi/README.md`.

### `tailscale-policy.sh` — the Tailscale access policy as a file in git

`scripts/tailscale-policy.sh` checks `network/tailscale/policy.hujson` with Tailscale and shows how it differs from the live policy; `--apply` makes it the live policy; `export` overwrites the file from the live policy. Details: `network/tailscale/README.md`.

### `pbs-host-key.sh` — PBS encryption keys for the Proxmox hosts' config backups

`scripts/pbs-host-key.sh` shows whether `ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml` exists; `--apply` makes one key per Proxmox installation (`pve-srv-1`, `minipc`) with `proxmox-backup-client` on pve-srv-2 and pipes them straight into SOPS. Create-only: a new key could not read the backups made with the old one, so it refuses when the file exists. The SOPS file is the recovery copy. Details in the script's header.

### `key-copies.sh` — the keys that decrypt the lab's data, for Vaultwarden and paper

`scripts/key-copies.sh` shows the PBS encryption keys (`pve-srv-1`, `minipc`; each key file for a Vaultwarden secure note, with a QR code) and the TrueNAS dataset keys (one JSON for a secure note "TrueNAS dataset keys", also the key file TrueNAS takes in Datasets > Unlock). It shows secrets, so the owner runs it in their own terminal; it refuses when its output is not a terminal. `--print` sends a page per PBS key and one for TrueNAS straight to the printer with `lp` (no file). `pbpaste | scripts/key-copies.sh --check` says which keys a saved copy matches, and which TrueNAS keys it lacks, without showing them. A TrueNAS entry that is not a 64-character hex key is reported and skipped (save the real ones with `scripts/truenas-datasets.sh keys`). Nothing is written to disk. Details in the script's header.

### `pve-monitor-token.sh` — read-only Proxmox tokens for the exporter on dock-prod

`scripts/pve-monitor-token.sh` shows whether the `prometheus@pve` user and its `dock-prod` token exist on pve-srv-1 and on the mini-PC cluster; `--apply` creates them and writes `apps/docker/monitoring/pve-exporter/pve.yaml.sops`; `--rotate` replaces both tokens. Details: `apps/docker/monitoring/pve-exporter/README.md`.

### `tailscale-devices.sh` — the tags of the tailnet's devices as a file in git

`scripts/tailscale-devices.sh` lists every device on the tailnet and compares its tags and key expiry with `network/tailscale/devices.tsv`; `--apply NAME` tags that one device and turns its key expiry off. Details: `network/tailscale/README.md`.

### `tailscale-dns.sh` — the tailnet's DNS settings as a file in git

`scripts/tailscale-dns.sh` shows how `network/tailscale/dns.json` (global nameservers, MagicDNS, search domains, split DNS) differs from the live settings; `--apply` makes the file live; `export` overwrites the file from the live settings. Details: `network/tailscale/README.md`.

### `tofu.sh` — OpenTofu without remembering the state steps

`scripts/tofu.sh vms` plans `opentofu/vms` and prints one line per resource that changes (with the settings that change), the warnings and the `Plan:` line; the full plan is in `opentofu/vms/tfplan.txt`. `scripts/tofu.sh vms apply` does the same, asks, and applies exactly that plan. The state is in Postgres on Athena (`apps/docker/tofu-state`), encrypted by OpenTofu: the script reads the database password and the encryption key from `opentofu/backend.sops.yaml`, and from the Mac it opens an SSH tunnel to Athena for the run (on Athena it connects directly). `bootstrap` (Athena itself) keeps its encrypted state in git instead, and the script stages it after an apply. Extra arguments go to `tofu plan` (`-target=...`). Needs `tofu` 1.10 or newer, `sops` with the age key, `jq` and `ssh`. Design: `opentofu/README.md`, State.

### `tofu-state-secrets.sh` — secrets of OpenTofu's state database

`scripts/tofu-state-secrets.sh` makes the database password and the state encryption key at random and writes them straight into SOPS: the password into `apps/docker/tofu-state/.env.sops` (for the container) and both into `opentofu/backend.sops.yaml` (for whoever runs `tofu`). Nothing is printed. It refuses to overwrite either file, because a new encryption key would lock every state out. Run once, from the Mac, then commit. Rotating the password: `apps/docker/tofu-state/README.md`.

### `pve-tofu-token.sh` — Proxmox API token for OpenTofu on pve-srv-1

`scripts/pve-tofu-token.sh [vms|pbs|vms-plan]` shows whether the role `Tofu`, the user `tofu@pve` and the token exist on pve-srv-1; `--apply` creates them and writes `opentofu/<folder>/proxmox.sops.yaml`; `--rotate` replaces the token. `vms-plan` is the read-only token for plans and drift checks (`tofu@pve!plan`, its own role `TofuPlan` with privilege separation), written to `opentofu/vms/proxmox-plan.sops.yaml`. Details: `opentofu/README.md`, Running it.

### `apply-on-merge.sh` and `tailscale-apply-secret.sh` — the tailnet follows main

`scripts/apply-on-merge.sh <before> <after>` is run by CI after a merge: it starts the Semaphore task that applies a changed Tailscale policy or DNS file (template `tailscale-apply`), a changed UniFi file in `network/unifi/` (template `unifi-apply`) or changed DNS records in `network/dns/hughboi.cc.tsv` (template `dns-records`); `--plan` only prints. `scripts/tailscale-apply-secret.sh` stores the write client for that in SOPS (hidden prompt). Details: `ansible/playbooks/ubuntu/tailscale-apply/README.md`.

### `merge-watch.sh` — deploy on merge, pulled by Athena

`scripts/merge-watch.sh` runs every minute on Athena (`ansible/playbooks/ubuntu/merge-watch`). When main has moved and CI's "All checks passed" is green for the new commit, it runs `deploy-on-merge.sh` and `apply-on-merge.sh` for the range since the last commit it handled. `MERGE_WATCH_MODE=plan` (the default) only writes what it would do to `~/.local/state/merge-watch/plan.log`; `live` starts the Semaphore tasks with a token from `ansible/semaphore/merge-watch.sops.yaml` (`scripts/merge-watch-token.sh`). It replaces CI's deploy jobs, so CI no longer needs `SEMAPHORE_API_TOKEN` (Audit-2026-12 S-41). Details: `ansible/playbooks/ubuntu/merge-watch/README.md`.

### `gitea-read-token.sh` — merge-watch's read-only Gitea token

`scripts/gitea-read-token.sh` (on the Mac) has Gitea's own command line on Athena make a token with the scope `read:repository` and pipes it into `ansible/semaphore/gitea-read.sops.yaml`; it is never printed. `merge-watch.sh` uses it to read CI's result for a commit, which needs a login once Gitea stops answering strangers (#798, H1). Commit the file afterwards. Rotate: run it again, merge, delete the older `merge-watch-<date>` token in Gitea.

### `gitea-registry-logins.sh` — who may pull images from Gitea

`scripts/gitea-registry-logins.sh [runner|setbook|liftr]` (on the Mac; no argument: runner and setbook) makes one Gitea token per client with the scope `read:package` and pipes it into that client's SOPS file: `apps/docker/gitea-runner/docker-config.json.sops` (CI job images) and `apps/kubernetes/talos/apps/setbook/gitea-registry.sops.yaml` (the pod's `imagePullSecrets`). Nothing is printed. Commit the files, merge, and run the Semaphore template `gitea-runner`.

### `truenas-smb.sh` — TrueNAS's SMB shares made from git

Reads `storage/truenas/smb-shares.tsv` and shows which shares are missing; `--apply` creates them. Create-only, except `rename OLD NEW [--apply]`, which gives a share a new name and the path the file lists for NEW (run it after its dataset was renamed): it never changes or deletes a share otherwise, and the shares made by hand before it are not in the file. Who may read and write is the dataset's access list (`storage/truenas/datasets.tsv`). Run it after `truenas-datasets.sh`.

### `config-drift.sh` — does the live configuration still match git?

`scripts/config-drift.sh` runs the read-only check of the UniFi firewall, networks, DHCP, Wi-Fi and client names and fixed addresses, the Tailscale policy, the Tailscale device tags, the Tailscale DNS settings the static DNS records in BIND, the Proxmox backup jobs, the PBS jobs and root@pam's second factor (twelve checks) and prints where live and git disagree; `--metrics FILE` also writes Prometheus metrics. It runs hourly on Athena. `scripts/tailscale-readonly-secret.sh` stores the read-only Tailscale login it uses. Details: `ansible/playbooks/ubuntu/config-drift/README.md`.
