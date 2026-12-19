---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# 6. Docker

> **Route: Docker** — for what must keep working when the Talos cluster doesn't: git, automation, DNS, the front door, sign-in and the vault, monitoring, notifications, CI. Apps go to [Talos](../9-talos/index.md); which route a service takes: [Deployment routes](../Deployment-Routes.md).

Each Docker service is a folder, `apps/docker/<service>/` (a `compose.yaml`, its config, its encrypted secrets, a README), and runs on exactly one host. Since Phase 4 of the [Roadmap](../Roadmap.md) (2026-12-15) the hosts are small single-purpose VMs, built by OpenTofu (`opentofu/vms`) and set up by a playbook each; dock-prod, the one built by hand, is being emptied and retired.

> ▸ **Build order:** [BUILD.md](../BUILD.md), Phase 5 (Athena), Phase 6 (the single-purpose VMs), Phase 7 (dock-prod while it exists).

| Page | What |
|---|---|
| [Deploy-On-Merge.md](Deploy-On-Merge.md) | How a merge deploys a service, with a health gate |
| [MANUAL.md](MANUAL.md) | Installing Docker by hand, for a host no playbook sets up |

## The hosts

| Host | Address | VM | Runs | Set up by |
|---|---|---|---|---|
| Athena | `10.10.10.8` | 108 | Gitea, Semaphore, BIND, tofu-state, the docs site ([3-athena](../3-athena/index.md)) | `ubuntu/setup-athena` |
| edge | `10.10.10.14` | 114 | Traefik, the front door for `*.hughboi.cc`: every route in `apps/docker/edge/dynamic/routes.yaml`, no Docker socket | `ubuntu/setup-edge` |
| auth | `10.10.10.16` | 116 | Pocket ID, oauth2-proxy, Vaultwarden: separate containers and data folders, no shared network | `ubuntu/setup-auth` |
| monitor | `10.10.10.12` | 112 | The central monitoring stack and ntfy | `ubuntu/setup-monitor` |
| runner | `10.10.10.11` | 111 | The Gitea Actions runner `hermes` (every CI job) | `ubuntu/setup-runner` |
| dock-prod | `10.10.10.10` | 110 | What hasn't moved yet: Jellyfin and both Immich instances (they need the Arc GPU), restic, and the Traefik that serves their names behind the edge | by hand (retiring) |
| ns2 (Le Potato) | `10.10.10.9` | — | The secondary BIND: built, not live yet | `ubuntu/setup-potato-bind9` |

Which service is on which host: `apps/docker/deploy-targets.txt`, the file the deploy reads (and the table below).

## Services

| Service | Host | Name | What |
|---|---|---|---|
| [gitea](../../apps/docker/gitea/README.md) | Athena | https://gitea.hughboi.cc | Git, CI, the container registry |
| [semaphore](../../apps/docker/semaphore/README.md) | Athena | https://semaphore.hughboi.cc | Runs the playbooks; can't deploy itself (`deploy-targets.txt` says how) |
| [bind9](../../apps/docker/bind9/README.md) | Athena | `10.10.10.8:53` | Internal DNS, with its Unbound sidecar and exporter; deployed by its own tested playbook |
| [tofu-state](../../apps/docker/tofu-state/README.md) | Athena | loopback only | OpenTofu's encrypted state |
| [docs](../../apps/docker/docs/README.md) | Athena | https://docs.hughboi.cc | This documentation as a site |
| [alloy-athena](../../apps/docker/alloy-athena/README.md) | Athena | — | Athena's logs and container metrics to the monitor VM |
| [edge](../../apps/docker/edge/README.md) | edge | https://edge.hughboi.cc (dashboard) | Traefik for every `*.hughboi.cc` name |
| [pocket-id](../../apps/docker/pocket-id/README.md) | auth | https://pocket.hughboi.cc | Sign-in (OIDC, passkeys) for everything |
| [oauth2-proxy](../../apps/docker/oauth2-proxy/README.md) | auth | https://auth.hughboi.cc | Pocket ID login in front of apps that have none |
| [vaultwarden](../../apps/docker/vaultwarden/README.md) | auth | https://vaultwarden.hughboi.cc | The password vault |
| [monitoring](../../apps/docker/monitoring/README.md) | monitor | https://grafana.hughboi.cc | Prometheus, the central Alertmanager, Grafana, Loki, uptime checks, the Proxmox exporter. Talos sends its metrics and alerts here |
| [ntfy](../../apps/docker/ntfy/README.md) | monitor | https://ntfy.hughboi.cc | Push notifications ([Notifications.md](../Notifications.md)) |
| [gitea-runner](../../apps/docker/gitea-runner/README.md) | runner | — | Every CI job; deployed by its playbook, not by CI |
| [jellyfin](../../apps/docker/jellyfin/README.md) | dock-prod | https://jellyfin.hughboi.cc | Media server, Arc GPU transcoding |
| [immich/home](../../apps/docker/immich/home/README.md) | dock-prod | https://immich.hughboi.cc | Photos |
| [immich/immich-2](../../apps/docker/immich/immich-2/README.md) | dock-prod | https://immich-2.hughboi.cc | The second Immich |
| [restic](../../apps/docker/restic/README.md) | dock-prod | — | dock-prod's backups to TrueNAS |
| [traefik](../../apps/docker/traefik/README.md) | dock-prod | — | Serves the names still on dock-prod, behind the edge; retired with dock-prod |
| [alloy-dock-prod](../../apps/docker/alloy-dock-prod/README.md) | dock-prod | — | dock-prod's logs, container and GPU metrics to the monitor VM |
| [bind9-secondary](../../apps/docker/bind9-secondary/README.md) | ns2 | — | The secondary BIND, once live |

Moved to Talos (2026-12): Paperless-ngx, Mealie, FreshRSS, Karakeep, Grimmory, SearXNG, RomM, ezBookkeeping, Fasten Health, AdGuard. To TrueNAS: Syncthing, FileBrowser Quantum. Retired, each with its reason: [`apps/docker/_sunset/`](../../apps/docker/_sunset/README.md).

## Rules

- **A merge is the deploy.** Change the folder, merge; merge-watch on Athena runs Semaphore's `sops-deploy` (or `bind9-deploy`) on the service's host after CI is green, and fails the run unless every container comes up healthy ([Deploy-On-Merge.md](Deploy-On-Merge.md)). Nothing is changed on a host by hand; `docker/repo-sync` fast-forwards each host's checkout to `main` every 15 minutes.
- **Secrets only as SOPS files** (`.env.sops`, or a whole config file as `*.sops`), decrypted on Athena and copied to the host for the deploy ([sops-secrets.md](../8-gitops/sops-secrets.md)).
- **Ports are published on the host's own address, never `0.0.0.0`,** and the `docker/published-ports-firewall` playbook (DOCKER-USER chain, default deny, from `host_vars`) decides who may reach them: on the single-purpose VMs, the web ports accept only the edge VM. `network_mode: host` only for BIND, which needs a fixed address.
- **Every container caps its logs:** a `json-file` logging block with `max-size: "20m"` and `max-file: "3"`; copy it from any compose file. Alloy ships those files to Loki. `docker/daemon-config` sets the same as the daemon default and caps journald at 1 GB. The cap applies when a container is recreated.
- **Real paths in compose files** (`/home/hughboi/data/<service>/…`, or `./config` next to the compose file); the `${DATA_ROOT}` convention is retired ([_sunset](_sunset/Global-File-Paths.md)).
- **Check that a bind mount really lands on the host** before trusting it: in 2026 Pocket ID ran for months with its database inside the container because of a stray quote in its volume line, and the first redeploy would have lost it ([the story](../incidents/2026-07-15-pocket-id-database-not-on-host.md)). Look at the host path with `ls`, not just `docker inspect`.
- **NFS before compose:** a service that writes to `/mnt/truenas/*` must not start without its mount, or it writes to the host's disk ([NFS mounts](../4-storage/TrueNAS/NFS-Client-Mounts.md)).
- **The two Immich instances run the same `IMMICH_VERSION`.**
- **Docker's address pool:** dock-prod ran out of networks once, and widening the pool carelessly took Docker down. It uses `172.17.0.0/16` in `/etc/docker/daemon.json` now; before changing a pool, list every subnet in use with `ip -4 addr show` ([the story](../incidents/2026-07-16-docker-network-pool.md)).

## Add a service

1. `apps/docker/<name>/compose.yaml` with the capped `logging:` block, a `.env.example` with the variable names, and a README.
2. Secrets: `scripts/sops-new.sh <name> KEY...` writes `.env.sops`. Never commit `.env`.
3. A line in `apps/docker/deploy-targets.txt` (host and `sops` or `plain`), a route in `apps/docker/edge/dynamic/routes.yaml` if it has a name, an uptime check in `apps/docker/monitoring/prometheus/uptime-targets.yaml`.
4. Merge: the merge deploys it.

## Maintenance

| What | When | How |
|---|---|---|
| Unused images removed (`docker/image-prune`) | weekly | scheduled job `docker-image-prune`, dock-prod and Athena; the runner has its own (`docker/ci-cleanup`) |
| `VACUUM ANALYZE` on every Postgres container (`docker/postgres-maintenance`) | monthly | scheduled job |
| Database dumps (`docker/db-dumps`), Pocket ID snapshots (`docker/pocket-id-backup`), the Vaultwarden backup (`vaultwarden/backup.yaml`) | daily, every 15 min, daily | systemd timers on the hosts ([Backup-Recovery.md](../Backup-Recovery.md)) |
| Containers that restart, run out of memory or stop answering | always | `ContainerRestarting`, `ContainerOutOfMemory`, `ContainerMemoryNearLimit`, and `EndpointDown` from the uptime checks, on the central Prometheus |

Everything on a timer: [Schedules.md](../Schedules.md).

## Open (2026-12-18)

- **Privileged containers:** cAdvisor on Athena, dock-prod and the monitor VM, and the Intel GPU exporter on dock-prod run `privileged: true`; scope them down.
- **The runner mounts `docker.sock` read-write** (root on that VM, audit C3). The VM holds no repo checkout, SOPS key or SSH key, and jobs get no socket; first-time contributors' PRs still need an approval rule.
- **dock-prod's last services** (Jellyfin, Immich, restic) move with the pve-nas step of Phase 4; then dock-prod and its Traefik retire.
