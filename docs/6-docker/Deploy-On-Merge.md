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

- **adguard**: it's the DNS for the whole LAN. It needs a checked rollout with rollback, like
  bind9-deploy has; until then it's done by hand.
- **gitea-runner**: the CI runner itself; a deploy started by CI would stop the job running it. Its own playbook, from Semaphore (`apps/docker/gitea-runner/README.md`). Gitea itself deploys on merge since the runner left its stack (2026-12-03).
- **semaphore**: it would restart under its own deploy task.

A new service directory without a line in the file makes the workflow fail with a message saying
so. Add the line in the same PR as the service.

## What a deploy does on the host (sops-deploy)

1. Pull `main` on the host, then check that the service's files there are the ones of the commit CI tested (`deploy_sha`). If a newer merge already changed them, this deploy stops for that service and the newer merge's own deploy, after its CI, puts them in place: nothing untested is ever deployed, even when two merges come close together.
2. List the service's files that changed since the commit it was last deployed from
   (`/home/hughboi/.deployed/<service>.rev`). If anything other than `*.md` changed, the
   containers are **recreated**. Without this, a change to a bind-mounted file (Traefik's
   `data/config.yaml`, `unbound.conf`) was pulled but never reached the running container.
3. Decrypt the secrets on Athena, copy them over, `docker compose up -d` (pulling images), then
   delete the decrypted `.env` again.
4. **Health gate**: every container of the service must be running, and healthy if it has a
   healthcheck, on two checks in a row. A crash, restart loop or unhealthy container fails the run
   immediately. A healthcheck still starting gets up to 2 minutes.
5. Record the deployed commit for step 2 next time.

Several services in one merge deploy one after another. The first failure stops the rest, and the
CI job goes red with the last 40 lines of the Semaphore task.

## When a deploy fails

If the run failed before Semaphore started anything (network, token), nothing changed on the
host. Re-run it: Gitea → Actions → *Deploy Docker services (manual re-run)* → **Run workflow**, with *before* = the
commit main was at before the merge and *after* = `main`.

There's no automatic rollback for sops-deploy. Undo it the GitOps way: revert the PR (Gitea's
"Revert" button, or `git revert <merge-sha>` on a branch + PR). Merging the revert deploys the
previous version through the same pipeline.

To look at what happened: the CI log has the Semaphore task link; Semaphore's task history has the
full Ansible output.

## Doing it by hand (no workflow, no script)

Everything the workflow does, you can do yourself:

1. **Semaphore UI** (normal manual route): Task Templates → `sops-deploy` → Run → `service` =
   the directory name under `apps/docker/` (e.g. `traefik`, `immich/home`), Limit = the host from
   `deploy-targets.txt`. For a service with no secrets, also set `allow_no_secrets` = `true`.
   BIND9: run `bind9-deploy` (its Limit is fixed to athena).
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
   Services with secrets need `scripts/sops-run.sh <service> up -d` instead, from a machine with
   the age key (see [8-gitops/sops-secrets.md](../8-gitops/sops-secrets.md)).

To see what a merge *would* deploy without starting anything (needs bash 4+, e.g. Homebrew's):

```sh
scripts/deploy-on-merge.sh <old-sha> <new-sha> --plan
```

## Setup (already done, for a rebuild)

1. Semaphore: a user API token (User → API Tokens), templates `sops-deploy` (survey vars
   `service`, optional `allow_no_secrets`; "Allow override Limit" on) and `bind9-deploy`
   (arguments `["--limit","athena"]`).
2. Gitea → repo Settings → Actions → Secrets: `SEMAPHORE_API_TOKEN`. The workflow talks to
   Semaphore at `http://10.10.10.8:3001` (directly on Athena's LAN address), not
   `https://semaphore.hughboi.cc`: that hostname goes
   through Traefik, so deploying Traefik would cut the deploy's own connection (first real run,
   2026-10-21, failed on exactly the DNS part). The project id defaults to 1 in the script. Don't store it as a
   secret: Gitea masks every secret's value in every CI log, so a secret `1` turns every 1 into `***`.
3. The runner needs `jq` and `curl` (the default `ubuntu-latest` runner image has both).
