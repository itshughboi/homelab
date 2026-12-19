---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# postgres-maintenance

Runs `VACUUM ANALYZE` on every database in every running PostgreSQL container on the Docker hosts (the `docker` group) and reports table bloat.

## What it does

Finds all containers using a Postgres image, connects to each, and runs `VACUUM ANALYZE` on all user databases. Also reports database sizes and flags tables with high dead tuple ratios. Does not stop containers — VACUUM does not lock tables.

## Run

```sh
scripts/semaphore-run.sh postgres-maintenance   # through Semaphore (template `postgres-maintenance`: both Docker hosts), from the repo root
(cd ansible && ansible-playbook playbooks/docker/postgres-maintenance/main.yaml -l dock-prod)   # by hand from the Mac, one host
```

## Affected services

Today (2026-12-18): Gitea and tofu-state on Athena, both Immich instances on dock-prod. Anything with a Postgres container on a Docker host is found by its image; the Talos apps' databases are not covered.

## Schedule

Monthly, on the 1st: the scheduled-jobs timers on Athena start the Semaphore template `postgres-maintenance`. Without periodic vacuuming, dead tuple accumulation causes noticeable query slowdowns over months.

## Target

`docker` group. The scheduled template sets no limit; by hand, `-l` picks one host.
