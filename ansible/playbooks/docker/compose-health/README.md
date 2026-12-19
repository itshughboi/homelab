---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# compose-health

Checks the health of every Docker Compose project on dock-prod and alerts if any container is stopped, unhealthy, or restarting.

## What it does

Searches `/home/hughboi/code` for `compose.yaml` files, inspects every container in each project, and flags containers in states other than `running`. Sends an ntfy alert if any issues are found. Read-only — makes no changes.

## Run

```sh
(cd ansible && ansible-playbook playbooks/docker/compose-health/main.yaml -l dock-prod)   # by hand from the Mac
```

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `ansible/semaphore/scheduled-jobs.tsv`; run it by hand. Continuous "is everything up" checks are the job of the central Prometheus and Alertmanager on the monitor VM (`apps/docker/monitoring`: `ContainerDown` and the uptime checks); this is a manual complement.

## Target

`docker` group, limited to `dock-prod` (`10.10.10.10`)
