---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

Deploy a Docker Compose service with SOPS-encrypted secrets, driven from Semaphore — no manual SSH into the target host required.

## How it works

1. Pulls the latest `homelab` repo on the target host (so `compose.yaml` is current)
2. Decrypts `apps/docker/<service>/.env.sops` **on the controller (Athena)** — the private age key never leaves Athena, the target host never needs `sops`/`age` installed at all
3. Copies the decrypted `.env` to the target host (mode `0600`), runs `docker compose up -d`, then deletes the decrypted copy from both the target host and the controller
4. **Recreates** the containers if any of the service's files (other than `*.md`) changed since the commit it was last deployed from (recorded in `/home/hughboi/.deployed/<service>.rev` on the host). Compose alone only notices compose/.env/image changes, so an edited bind-mounted config file was pulled but never reached the running container
5. **Health gate**: every container of the service must be running (healthy, if it has a healthcheck) on two checks in a row, or the run fails. Then records the deployed commit for step 4

`-e allow_no_secrets=true` deploys a service that has no secrets at all (no `.env.sops`, no `*.sops`). Normally runs automatically on merge: [docs/6-docker/Deploy-On-Merge.md](../../../../docs/6-docker/Deploy-On-Merge.md).

Equivalent of `./scripts/sops-run.sh <service> up -d` run by hand, but from Semaphore instead of a manual SSH session.

## Gotchas

**Never run this via Semaphore's "Dry Run" option.** Dry run puts Ansible in check mode, and `ansible.builtin.command` (used for the `sops` decrypt step) doesn't support check mode — it silently reports "skipping" instead of running, which cascades into the next task failing with "Could not find or access `/tmp/sops-deploy-<service>.env` on the Ansible Controller". This looks like a playbook bug but isn't one — a normal (non-dry-run) run works fine.

**Services with anonymous (unnamed) Docker volumes can silently attach to the wrong data.** This playbook's deploy task (`community.docker.docker_compose_v2`) doesn't set an explicit `project_name` — it defaults to the basename of `project_src` (i.e. `apps/docker/<service>`), same as plain `docker compose`. If a service's `compose.yaml` has anonymous volumes (`volumes: data:` with no `name:` key), Compose prefixes them with that project name at runtime. This is fine as long as the project name never changes — but if it ever does (a directory rename, or an explicit `project_name` ever gets added to this playbook), Compose creates **brand-new empty volumes** instead of attaching to the service's real data, with no error. Before the *first* `sops-deploy` run for any service holding real data, verify: `cd apps/docker/<service> && docker compose config | tail -5` should show the volume names you expect already exist (`docker volume ls`). See [docs/Backup-Recovery.md](../../../../docs/Backup-Recovery.md#ad-hoc-back-up-a-docker-named-volume-before-a-risky-change) for the full pre-cutover check-and-backup pattern.

## Requirements

The service needs a committed `apps/docker/<service>/.env.sops` (or `-e allow_no_secrets=true`). A new one, from any machine (encrypting needs only the public keys):

```sh
scripts/sops-new.sh <service> KEY [KEY...]
```

It asks for each value (hidden) and writes `apps/docker/<service>/.env.sops`; commit it on the service's branch ([sops-secrets.md](../../../../docs/8-gitops/sops-secrets.md#make-and-change-secrets)).

### Config-as-secret services (no separate .env)

Some services (e.g. `fasten-health`) bake secrets directly into a config file instead of reading them from env vars — there's no `.env` to encrypt, the config file itself is the secret. For those, commit `<filename>.<ext>.sops` instead of (or alongside) `.env.sops` — this playbook auto-detects and decrypts any `*.sops` file (other than `.env.sops`) straight to its real filename (`config.yaml.sops` → `config.yaml`) on the target host. No migrate-script equivalent exists yet — encrypt by hand:

```sh
sops --encrypt --config .sops.yaml \
  --filename-override apps/docker/<service>/<filename>.<ext>.sops \
  apps/docker/<service>/<filename>.<ext> \
  > apps/docker/<service>/<filename>.<ext>.sops
git add apps/docker/<service>/<filename>.<ext>.sops
git commit -m "chore(<service>): add SOPS-encrypted <filename>"
git push
```

`--filename-override` is required — SOPS matches `.sops.yaml`'s creation rules against the *input* file path by default, and the real input here (`config.yaml`, no `.sops` in the name) won't match `apps/docker/.*\.sops$` on its own. `sops-migrate.sh` does the same thing for `.env` under the hood.

Unlike `.env`, decrypted config-secret files are **not** deleted from the target host after deploy — such services read their config continuously from disk, not just at container-start, so it needs to stay in place. Keep the plaintext copy out of `.gitignore` exceptions for that service directory regardless.

## Usage

Every service lives on exactly one host of the `docker` group (dock-prod, Athena, the single-purpose VMs); `apps/docker/deploy-targets.txt` says which. **Always limit the run to the host that runs the service** — the playbook fails fast if a run targets more than one host, so you can't accidentally deploy a service to the wrong place.

```sh
# through Semaphore (template `sops-deploy`), from the repo root. most services run on dock-prod:
scripts/semaphore-run.sh sops-deploy --limit dock-prod service=ntfy

# management-plane services (gitea, semaphore) run on athena:
scripts/semaphore-run.sh sops-deploy --limit athena service=gitea

# the playbook directly only works where the homelab age key is (Athena), because it decrypts on the controller:
(cd ansible && ansible-playbook playbooks/docker/sops-deploy/main.yaml -e service=ntfy -l dock-prod)
```

**If a deploy fails** (an image that can't be pulled, a compose error), the playbook still removes the decrypted `.env` from the target and the temp files on Athena (`block`/`always`), then reports the failure. Until 2026-10-20 a failed run left the plaintext `.env` on the target host.

**As a Semaphore Task Template:** it is `sops-deploy` in `ansible/semaphore/templates.json`: the shared inventory, `service` (and optional `allow_no_secrets`) as Survey Variables, so one template deploys any migrated service — don't create a separate template per service. The template has no fixed limit and allows the limit to be set per run: the pipeline (`scripts/deploy-on-merge.sh`) passes the host from `apps/docker/deploy-targets.txt`, and by hand `scripts/semaphore-run.sh sops-deploy --limit HOST service=NAME` does the same. BIND9 is not deployed with this playbook: it has its own, `docker/bind9-deploy`.

## Adding a new target host

This playbook targets the `docker` group in the shared inventory `ansible/inventories/hosts.ini` (there are no per-playbook inventory files anymore). To add a host:

1. Add it under `[docker]` in `ansible/inventories/hosts.ini`.
2. Make sure the repo is cloned at `/home/hughboi/homelab` on the new host — the playbook's `remote_repo_dir` is hardcoded to that path. A clone elsewhere breaks the deploy silently.
3. Give each service on the new host a line in `apps/docker/deploy-targets.txt` — every run must be limited to the single host that runs the service, or the playbook's multi-host guard aborts the run.

No `sops`/`age` install needed on the new host — decryption always happens on the controller (Athena).
