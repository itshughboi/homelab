---
tags: [area/talos, type/history]
reviewed: 2026-12-19
---

# 2026-10-20: every app on the first Talos lab

The first round: each app from the Docker list started empty on the two-worker lab on pve-srv-1, to prove that it runs on Talos at all. This is what came out of it. It stood in `apps/kubernetes/talos/README.md` until 2026-12-19; how the cluster works today is there.

## Results (2026-10-20)

Memory is the measured working set of a fresh instance (all pods, `kubectl top`). Real data and background jobs (Immich ML, OCR, indexing) will use more.

| App | URL (`*.talos.hughboi.cc`) | Memory | Notes |
|---|---|---|---|
| Homepage | home | 86 Mi | Talos dashboard (below) |
| oauth2-proxy | Pocket ID login in front of Prometheus, Longhorn, Hubble, Headlamp (`auth.talos.hughboi.cc`); Argo CD uses Pocket ID directly. [runbook 15](../9-talos/15-SSO.md) |
| SearXNG | search | 120 Mi | |
| ntfy | (sunset) | 10 Mi | Retired 2026-12-02: alerts come from outside what they watch, so the one ntfy is on dock-prod (`ntfy.hughboi.cc`); nothing sent to this copy. Manifests in `_sunset/ntfy` |
| Vaultwarden | (sunset) | 8 Mi | Retired 2026-10-22: the Docker Vaultwarden on dock-prod is the one vault. Manifests in `_sunset/vaultwarden` |
| Pocket ID | (sunset) | 14 Mi | Retired 2026-12-02: an empty lab copy; every login (oauth2-proxy here included) uses the Docker one, `pocket.hughboi.cc`. Manifests in `_sunset/pocket-id` |
| Mailrise | (sunset) | 35 Mi | Retired 2026-10-22 with the Docker one: nothing sends email any more (`docs/Notifications.md`). Manifests in `_sunset/mailrise` |
| FreshRSS | freshrss | 18 Mi | |
| Gatus | (sunset) | 32 Mi | Replaced by blackbox uptime checks (central stack since 2026-10-22, monitor VM since 2026-12-07: `apps/docker/monitoring/prometheus/uptime-targets.yaml`) + the Grafana **Uptime** dashboard |
| Fasten Health | fastenhealth | 22 Mi | |
| Mealie | mealie | 270 Mi | |
| ezBookkeeping | bookkeeping | 395 Mi | incl. MySQL |
| Syncthing | syncthing | 15 Mi | sync port on its own LB IP |
| AdGuard | adguard | 52 Mi | **DNS on 10.10.10.72**, blocking verified |
| PVE exporter | (sunset) | 35 Mi | Moved to the central stack 2026-11-27 (`apps/docker/monitoring/pve-exporter`, on the monitor VM) |
| Storage exporters | (metrics) | – | PBS, Synology (SNMPv3), TrueNAS (Graphite push on 10.10.30.73); [runbook 10.7](../9-talos/10-Observability.md#107-storage-dashboards) |
| n8n | (sunset) | 304 Mi | incl. Postgres. Retired 2026-10-25, on Docker too. Manifests in `_sunset/n8n` |
| Home Assistant | (sunset) | 385 Mi | Retired 2026-12-02: comes back as a Home Assistant OS VM on Proxmox (USB passthrough, NIC on IoT), not a pod. Manifests in `_sunset/home-assistant` |
| Jellyfin | (sunset) | 204 Mi | Retired 2026-10-21: the Docker Jellyfin has the GPU. Manifests in `_sunset/jellyfin` |
| UniFi | (removed) | 513 Mi | Tested, then removed: the controller stays off-cluster (moving to Athena) |
| RomM | romm | 357 Mi | **Production** at romm.hughboi.cc since 2026-12-09 (moved from Docker). Library, saves and cache on TrueNAS (`Gaming` share); `apps/romm/README.md` |
| Change Detection | (sunset) | 1093 Mi | headless Chrome is most of it. Not used: moved to `_sunset/` |
| Hoarder | hoarder | 433 Mi | incl. Meilisearch + Chrome |
| Paperless-ngx | paperless | 724 Mi | webserver 527, Tika 154 |
| Tube Archivist | yt | 2144 Mi | Elasticsearch 1.5 Gi |
| Immich | (sunset) | 1362 Mi | Retired 2026-10-22: the Docker instances (Immich, immich-2) have the GPU. Manifests in `_sunset/immich` |
| **All 26 apps** | | **~8.9 Gi** | |

Platform cost on the workers is about **5 Gi** (Longhorn ~2.0, kube-prometheus-stack ~2.1, Cilium, Argo CD, Traefik, cert-manager, ExternalDNS). Each control plane uses 2.3–2.7 Gi of 4 Gi (kube-apiserver ~1 Gi).

**Running now (2026-12-12, from git):** the folders in `apps/`, none parked (Tube Archivist retired 2026-12-12: the Docker one on dock-prod is the real one). Hoarder, paperless-ngx and tube-archivist were parked (`replicas: 0`) to stay under ~80% memory on the first lab's 2 × 8 Gi workers; the cluster now has 3 × 20 Gi workers and their manifests run again. The retired apps are in `_sunset/` (see its README).

### Sizing for the 3-host cluster (1 CP + 1 worker per host)

Built 2026-11-07 with 6 Gi control planes and 20 Gi workers (`opentofu/talos/variables.tf`). The estimate it came from:

- Apps (~9 Gi) + platform (~5 Gi) + 30% headroom for real data and spikes ≈ **18 Gi** of worker memory in use.
- Survive one worker being down (maintenance or failure): the other two must hold it all, so **≥ 10–12 Gi per worker**. 12 Gi × 3 is comfortable.
- Control planes: 4 Gi works today at ~70%. Give them **6 Gi** once the cluster holds everything.
- CPU was never the bottleneck (workers ≤ 15% steady; spikes are image pulls, DB init, Elasticsearch and Chrome).

## What broke, and the fix

Every one of these would also have failed on k3s (the base manifests had never actually run). They are fixed in the app's manifests (and in the k3s copies) unless marked *(overlay)*.

| App | Symptom | Cause | Fix |
|---|---|---|---|
| All 6 Postgres | `initdb: directory … not empty (lost+found)` | Data dir was the volume root | `PGDATA=/var/lib/postgresql/data/pgdata` |
| file-browser, jellyfin, unifi, ezbookkeeping, semaphore, n8n, TA-Elasticsearch | `permission denied` on their volume | Non-root image, root-owned block volume (Docker bind mounts hid this) | Pod `fsGroup` (+ `fsGroupChangePolicy: OnRootMismatch`) |
| ezbookkeeping, romm | DB `Access denied for user` | `MYSQL_USER` without `MYSQL_PASSWORD`, so the entrypoint never creates the user | `MYSQL_PASSWORD` from the app's secret |
| paperless | Postgres refuses to init | No `POSTGRES_PASSWORD` (secret only has `PAPERLESS_DBPASS`) | Map it from `PAPERLESS_DBPASS` |
| semaphore | `panic: value of field 'Port'… tcp://…` | Service link `SEMAPHORE_PORT` | `enableServiceLinks: false` |
| searxng | `--port 'tcp://…' is not a valid integer` | Service link `SEARXNG_PORT` | `enableServiceLinks: false` |
| ntfy | `exec: "serve": not found` | `command:` replaced the image entrypoint | `args: ["serve", …]` |
| AdGuard | `config: cannot construct !!seq into string` | Hand-written pre-v0.107 seed, no `schema_version` | Seed regenerated by AdGuard v0.107.77 itself (schema 34), original intent re-applied |
| mailrise | `no Apprise configs` | Every target commented out | *(overlay)* in-cluster ntfy target. Production targets carry tokens, so they belong in a Secret |
| romm | MariaDB never Ready | `mysqladmin` probe; MariaDB 11 dropped the `mysql*` aliases | `mariadb-admin ping` |
| hoarder | `ImagePullBackOff` | `gcr.io/zenika-hub` now returns 401 | `zenika/alpine-chrome:124` (Docker Hub) |
| tube-archivist | `Couldn't import Django` | Forced `runAsUser: 1000`; v0.5 starts as root and drops to `HOST_UID` | Removed `runAsUser` |
| tube-archivist ES | Never Ready | Anonymous health probe vs `xpack.security` (401) | Authenticated `curl` probe |
| tube-archivist | Never Ready | `/api/ping/` needs auth in v0.5 (403); probe Host = pod IP (Django 400) | `/api/health/` + `Host: localhost` header |
| immich | Server exits 1 | `start.sh immich` (deprecated v1.118) | Image entrypoint |
| immich | Killed by liveness | `/api/server-info/ping` renamed (404) | `/api/server/ping` |
| immich | Server won't start on the old DB image | pgvecto.rs image is obsolete for v2 | *(overlay)* `ghcr.io/immich-app/postgres` (VectorChord), Valkey |
| fasten-health | v1.x needs an encryption key | Manifest written for v0.0.8 | *(overlay)* `FASTEN_ENCRYPTION_KEY` from a secret |
| pocket-id | | v2 reads `APP_URL` (k3s secret used `PUBLIC_APP_URL`) | lab secret sets both |
| Home Assistant | `400 Bad Request` via Traefik | `trusted_proxies` listed Docker networks | *(overlay)* `configuration.yaml` as a ConfigMap trusting the pod network; recorder via `!secret` |
| Jellyfin | `insufficient free space` | Needs ≥ 2 GiB free on `/config` and `/cache` | Lab cap raised to 5 Gi |
| Traefik | Values rejected by chart 42 | Old chart schema | Migrated (k3s + Talos values) |
| Traefik | Most routes 404 on k3s | `ingressClass` set + routes without the annotation | `ingressClass` removed, annotation stripped everywhere |
| ExternalDNS | Ignored the Service | ≥ 0.20 uses `external-dns.kubernetes.io/` (not `.alpha.`) | New prefix |

**Production (Docker) issues found but not changed here:**
- **hoarder**: `gcr.io/zenika-hub/alpine-chrome:124` can no longer be pulled. The next `docker compose pull` breaks Chrome → use `zenika/alpine-chrome:124`.
- **immich**: `command: ["start.sh", "immich"]` with `IMMICH_VERSION=release` exits on current releases → drop the `command`.
- `docs/6-docker` service table has 8 stale hostnames (it says `status.`, `rss.`, `sync.`, `tube.`, `vault.`, `health.`, `money.`, `cd.`; live are `gatus.`, `freshrss.`, `syncthing.`, `yt.`, `vaultwarden.`, `fastenhealth.`, `bookkeeping.`, `change.`).
- The `*.hughboi.cc` wildcard has a 3-day TTL: a name looked up before its record exists stays cached in AdGuard.

## Lessons from this round

- **N+1 capacity.** With two workers at ~75%, draining one put everything on the other: 98% CPU, probe timeouts, restarts. Deploying Immich on top of an 85%-full node triggered the kernel OOM killer and the node went NotReady. Rolling maintenance needs a spare node's worth of headroom.
- **No automatic rebalancing** (see above).
- **Topology spread + tainted control planes.** Without `nodeTaintsPolicy: Honor`, the control planes count as empty domains and the second Traefik replica never schedules.
- **`kubectl apply` of a bare Namespace strips labels** set elsewhere (it removed `privileged` from home-assistant). `deploy.sh` only creates missing namespaces; labels belong in the Namespace manifests.
- **Longhorn rebuilds 5 replicas per node at a time.** After a node returns, wait for every volume to be `healthy` before touching the next node (the first lab's `resize-vm.sh`, now `talos/_sunset/lab-pve-srv-1/scripts/resize-vm.sh`, did this).
- **Docker → Kubernetes gotchas** cover most of the table above: volume ownership (`fsGroup`), service-link env vars, entrypoint vs `command`, probes against auth-protected endpoints, Host header checks.
