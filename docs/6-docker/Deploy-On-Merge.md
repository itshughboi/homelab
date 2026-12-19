---
tags: [area/docker, type/reference]
reviewed: 2026-12-18
---

# Deploy on merge (Docker services)

Merging a PR that changes `apps/docker/<service>/` deploys that service. Nobody SSHes into a host and nobody clicks "Run" in Semaphore: git is the trigger, the same way Argo CD does it for the Kubernetes routes.

Since 2026-12-12 the deploy is started by merge-watch on Athena (`ansible/playbooks/ubuntu/merge-watch`), not by CI: CI used to hold a Semaphore token that any pushed branch could read (Audit-2026-12 S-41). Re-running a deploy: [merge-watch README](../../ansible/playbooks/ubuntu/merge-watch/README.md).

```
PR merged to main
  └─ Gitea Actions: .gitea/workflows/ci.yaml, every check green for the merged commit (ci-ok)
       └─ merge-watch on Athena (every minute) → scripts/deploy-on-merge.sh: which services changed? where do they run?
            └─ Semaphore API: start sops-deploy (Limit = host) or bind9-deploy, one at a time
                 └─ Ansible on the host: pull, decrypt secrets, docker compose up, health gate
```

The deploy only starts after **All checks passed** (`ci-ok`) for the very commit being deployed: a merge that turns CI red deploys nothing, and the next green merge deploys the whole range.

Neither the CI runner nor merge-watch touches a host. merge-watch calls Semaphore's API over localhost with a token from SOPS that only Athena can decrypt; Semaphore holds the SSH key and the SOPS age key.

## What decides where a service goes

[`apps/docker/deploy-targets.txt`](../../apps/docker/deploy-targets.txt), one line per service:

| mode | What a merge does |
|---|---|
| `sops` | Runs the `sops-deploy` template with `service=<name>` and Limit = the host |
| `plain` | Same, plus `allow_no_secrets=true` (the service has no `.env.sops` or `*.sops` files) |
| `bind9` | Runs the `bind9-deploy` template (sandbox test, verify, auto-rollback) |
| `manual` | Nothing. merge-watch logs a warning with the note from the file |

`manual` services and why:

- **gitea-runner**: the CI runner itself; a deploy started by CI would stop the job running it. Its own playbook, from Semaphore (`apps/docker/gitea-runner/README.md`). Gitea itself deploys on merge since the runner left its stack (2026-12-03).
- **semaphore**: it would restart under its own deploy task.
- **bind9-secondary**: the Le Potato isn't live yet; it becomes automatic with its own template once it is.

A new service folder without a line in the file stops the deploy after the merge (`deploy-on-merge.sh` names it, merge-watch reports it on ntfy `ci`); CI doesn't catch it before. Add the line in the same PR as the service.

## What a deploy does on the host (sops-deploy)

1. Pull `main` on the host, then check that the service's files there are the ones of the commit CI tested (`deploy_sha`). If a newer merge already changed them, this deploy stops for that service and the newer merge's own deploy, after its CI, puts them in place: nothing untested is ever deployed, even when two merges come close together.
2. List the service's files that changed since the commit it was last deployed from (`/home/hughboi/.deployed/<service>.rev`). If anything other than `*.md` changed, the containers are **recreated**. Without this, a change to a bind-mounted file (Traefik's `data/config.yaml`, `unbound.conf`) was pulled but never reached the running container.
3. Decrypt the secrets on Athena, copy them over, `docker compose up -d` (pulling images), then delete the decrypted `.env` again.
4. **Health gate**: every container of the service must be running, and healthy if it has a healthcheck, on two checks in a row. A crash, restart loop or unhealthy container fails the run immediately. A healthcheck still starting gets up to 2 minutes.
5. Record the deployed commit for step 2 next time.

Several services in one merge deploy one after another. The first failure stops the rest; ntfy topic `ci` says what went live and what failed, with the Semaphore task to look at.

## When a deploy fails

A failed deploy is not retried. If it failed before Semaphore started anything (network, token), nothing changed on the host: deploy the range again by pointing merge-watch at the commit before it ([merge-watch README](../../ansible/playbooks/ubuntu/merge-watch/README.md#re-run-a-deploy)).

There's no automatic rollback for sops-deploy. Undo it the GitOps way: revert the PR (Gitea's "Revert" button, or `git revert <merge-sha>` on a branch and a PR). Merging the revert deploys the previous version through the same pipeline.

What happened: Semaphore's task history has the full Ansible output; `journalctl -u merge-watch` on Athena shows what merge-watch started.

## Doing it by hand

Everything merge-watch starts, you can start yourself:

1. **Semaphore UI** (normal manual route): Task Templates → `sops-deploy` → Run → `service` = the directory name under `apps/docker/` (e.g. `traefik`, `immich/home`), Limit = the host from `deploy-targets.txt`. For a service with no secrets, also set `allow_no_secrets` = `true`. BIND9: run `bind9-deploy` (its Limit is fixed to athena).
2. **Ansible CLI on Athena**, same playbook:
   ```sh
   cd ~/homelab/ansible
   ansible-playbook -i inventories/hosts.ini playbooks/docker/sops-deploy/main.yaml \
     -l dock-prod -e service=traefik
   ```
3. **Directly on the host** (emergency, e.g. Semaphore is down):
   ```sh
   ssh hughboi@10.10.10.10
   cd ~/homelab && git pull
   cd apps/docker/traefik
   docker compose up -d --force-recreate   # --force-recreate if a mounted config file changed
   ```
   Services with secrets need `scripts/sops-run.sh <service> up -d` instead, from a machine with the age key (see [8-gitops/sops-secrets.md](../8-gitops/sops-secrets.md)).

To see what a merge *would* deploy without starting anything (needs bash 4+, e.g. Homebrew's):

```sh
scripts/deploy-on-merge.sh <old-sha> <new-sha> --plan
```

## Setup (for a rebuild)

1. Semaphore: the templates from git (`scripts/semaphore-templates.sh --apply`): `sops-deploy` (survey vars `service`, optional `allow_no_secrets`, Limit set per run) and `bind9-deploy` (fixed to athena).
2. A Semaphore API token for merge-watch, encrypted in `ansible/semaphore/merge-watch.sops.yaml` (`scripts/merge-watch-token.sh`). It is sent to Semaphore over Athena's loopback only; CI holds no Semaphore token.
3. merge-watch itself: `ansible/playbooks/ubuntu/merge-watch` on Athena.
