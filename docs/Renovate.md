---
tags: [area/gitops, type/reference]
---

# Renovate: updates that propose (and mostly merge) themselves

Live since 2026-10-22. Every version in this repo is pinned (images, Helm charts, Talos, Cilium, OpenTofu providers, CI actions, Ansible collections). Renovate notices newer versions and opens a PR per update; the safe ones merge themselves once CI is green, and the merge deploys them (Docker: deploy-on-merge, Talos: Argo CD). You only see what needs a human.

## How it runs

| | |
|---|---|
| Where | `.gitea/workflows/renovate.yaml` on the Gitea runner, image `renovate/renovate` (pinned; Renovate updates itself) |
| As whom | Gitea user **`renovate-bot`** (collaborator with write). Token: repo Actions secret `RENOVATE_TOKEN`, scopes repo + issue write, user/org/misc read. Created with `gitea admin user create` / `generate-access-token` on Athena |
| When | Twice a day (03:17 and 15:17 Denver). **New PRs only on Mondays 1-6 am**: one weekly batch, so containers don't restart every day. Every run merges PRs that may merge themselves and whose CI passed |
| Overview | The **Dependency Dashboard** issue lists every pending update; tick a box there to ask for one outside the schedule |
| Config | `renovate.json` (validated with `renovate-config-validator`) |
| Wait | A release is proposed once it is **3 days old** (`minimumReleaseAge`), so a bad release is usually pulled before it reaches the lab. Since Renovate 42 an update whose registry gives no release date waits for ever ("Pending Status Checks" on the dashboard). ghcr.io gives none, so its images skip the wait (`timestamp-optional`) and never merge themselves instead: a person is the guard. Docker Hub images keep the wait |

Run it now: Gitea → Actions → Renovate → *Run workflow* (set `dry_run: true` to only see what it would do).

## What merges itself

| Update | What happens |
|---|---|
| patch, digest, pin (e.g. `1.4.2` → `1.4.3`) | **merges itself** after CI is green |
| CI actions, minor and patch | merges itself |
| Renovate's own image | merges itself |
| minor (e.g. `1.4` → `1.5`) | PR for you |
| major | PR for you, label `major` |
| Talos, Cilium, Argo CD platform charts | PR for you; merging is only half of the upgrade (Talos runbook 12.4/12.6) |
| Core infrastructure (BIND, Gitea and its runner, Longhorn, Argo CD, Cilium, Traefik) | always a PR, even for a patch, label `core-infra` |
| Images from ghcr.io (Mealie, Karakeep, Grimmory, Homepage, Paperless, …) | always a PR: they skip the 3-day wait (see Wait above) |
| Critical apps: Vaultwarden, Pocket ID, AdGuard, Unbound, Semaphore, restic, ntfy, UniFi, Immich, Paperless, Home Assistant | always a PR, even for a patch, label `needs-approval` (the label comes from `.gitea/labels.tsv`, created with `scripts/gitea-labels.sh --apply`; since 2026-12-01, after a Vaultwarden patch merged and deployed itself) |
| Databases and search indexes (Postgres, MySQL, MariaDB, Mongo, Redis, Valkey, Meilisearch, Elasticsearch, InfluxDB) | always a PR |
| OpenTofu providers | PR (state schema changes) |
| Monitoring stack | grouped into one PR |
| Immich server + machine learning | grouped (they must match) |
| setbook (`apps/setbook`: Go and Node images, Go modules, web packages) | one grouped PR, never merged by itself: a merge builds the image (Semaphore `setbook-image`, from `scripts/apply-on-merge.sh`), but the pod runs it only after a restart by hand; `go mod tidy` keeps `go.sum` in step |
| MariaDB minor/major (a jump between LTS lines) | off: a database upgrade, done by hand |

Renovate merges itself (`platformAutomerge: false`) only after it has seen the PR's CI succeed. Gitea's own "merge when checks succeed" is not used. When this was set up `main` required no status checks, so Gitea could have merged before CI finished; `main` now requires the one status `All checks passed` (`.gitea/workflows/ci.yaml`), and the setting in `renovate.json` has stayed as it was.

Not watched: anything in a `_sunset/` folder (k3s included), generated Talos files.

## Steering it

- **Don't want an update yet:** close its PR; Renovate won't reopen that version. Or add a `packageRules` entry with `"enabled": false` for the package.
- **Hold something back** (e.g. pgvecto-rs for Immich): already a rule in `renovate.json`.
- **An app should always wait for you:** add its image name to the last rule in `renovate.json` ("Critical apps"). That rule has to stay last: Renovate applies the rules top to bottom and the last match wins.
- **Something broke after an auto-merge:** revert the merge commit in Gitea (a PR), and add a rule so that package needs review.
- **Turn Renovate off:** disable the workflow (Gitea → Actions → Renovate → Disable) or delete the `RENOVATE_TOKEN` secret.
