---
tags: [area/docker, type/readme]
reviewed: 2026-12-19
---

# Docker services

One folder per service: `compose.yaml`, its config, its secrets encrypted with SOPS (`*.sops`). A merge to `main` deploys what changed and checks that it came up healthy ([how](../../docs/6-docker/Deploy-On-Merge.md)); `deploy-targets.txt` says which host each folder goes to.

| Host | Services |
|---|---|
| Athena `10.10.10.8` | [gitea](gitea/README.md), [semaphore](semaphore/README.md), [bind9](bind9/README.md), [tofu-state](tofu-state/README.md), [docs](docs/README.md), [alloy-athena](alloy-athena/README.md) |
| dock-prod `10.10.10.10` | [jellyfin](jellyfin/README.md), [music](music/README.md), [audiolab](audiolab/README.md), [immich](immich/README.md), [restic](restic/README.md), [traefik](traefik/README.md), [alloy-dock-prod](alloy-dock-prod/README.md) |
| runner `10.10.10.11` | [gitea-runner](gitea-runner/README.md) |
| monitor `10.10.10.12` | [monitoring](monitoring/README.md), [ntfy](ntfy/README.md) |
| edge `10.10.10.14` | [edge](edge/README.md) |
| auth `10.10.10.16` | [pocket-id](pocket-id/README.md), [oauth2-proxy](oauth2-proxy/README.md), [vaultwarden](vaultwarden/README.md) |
| ns2 `10.10.10.9` (not built yet) | [bind9-secondary](bind9-secondary/README.md) |

## Add a service

1. `apps/docker/<name>/` with `compose.yaml` (image pinned to an exact version, a healthcheck, no port open to the LAN unless it must be) and a README.
2. Secrets: a `.env.sops` made by a script that pipes the values into sops, and a row in the [secrets inventory](../../docs/5-security/Secrets-Inventory.md).
3. A line in `deploy-targets.txt`: host, and `sops` or `plain`.
4. Its address: a route in [`edge/dynamic/routes.yaml`](edge/dynamic/routes.yaml), behind `pocket-login` if it has no login of its own, and a record in `network/dns/hughboi.cc.tsv`.
5. Its uptime check in `monitoring/prometheus/uptime-targets.yaml`, its tile in `apps/kubernetes/talos/apps/homepage/config/services.yaml`, and its backup if it keeps data ([docs/Backup-Recovery.md](../../docs/Backup-Recovery.md)).

Retired services are in [_sunset](_sunset/README.md).
