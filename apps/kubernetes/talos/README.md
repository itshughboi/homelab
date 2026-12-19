---
tags: [area/talos, type/readme]
reviewed: 2026-12-18
---

# Talos lab: platform + every self-hosted app

Every user-facing app from the Docker service list ([docs/6-docker](../../../docs/6-docker/index.md)) running on the Talos lab cluster (runbook: [docs/9-talos](../../../docs/9-talos/index.md)), except UniFi (kept off-cluster by design). **This tree is self-contained**: each app's manifests live in `apps/<app>/` next to its `kustomization.yaml`. They started as copies of the k3s manifests (fixed where they were broken); k3s was never built and its tree is retired (`apps/kubernetes/_sunset/k3s/`). Everything is served on **`*.talos.hughboi.cc`**, so nothing can shadow production `*.hughboi.cc`.

Fresh, empty instances: no data was copied. That proves each app runs on Talos. Moving data from Docker is a separate, per-app step ([runbook 11.7](../../../docs/9-talos/11-Apps.md#117-move-an-app-from-docker)).

Argo CD deploys this tree from git ([runbook 9](../../../docs/9-talos/09-GitOps-ArgoCD.md)). By hand / break-glass:

```bash
source talos/lab/env.sh
apps/kubernetes/talos/deploy.sh             # bootstrap Argo CD (+ its secrets) and the root app
apps/kubernetes/talos/deploy.sh --direct    # break-glass: platform + all apps without Argo CD
apps/kubernetes/talos/apps.sh mealie romm   # just these apps
apps/kubernetes/talos/secret.sh put …       # add an encrypted secret (runbook 8)
apps/kubernetes/talos/restore-drill.sh      # prove Longhorn backups restore (runbook 6.5)
apps/kubernetes/talos/move-from-docker.sh searxng   # copy an app's data in from dock-prod (runbook 11.7)
apps/kubernetes/talos/sso-clients.sh        # Pocket ID clients for Argo CD, oauth2-proxy, Karakeep, Mealie (runbook 15)
apps/kubernetes/talos/pve-token.sh homepage # read-only Proxmox token for Homepage (pbs-token.sh: the PBS one)
```

Dashboard: **https://home.hughboi.cc** (Homepage, same layout as the Docker one, plus live Kubernetes status).

## Layout

```
apps/kubernetes/talos/
  argocd/                # root app, AppProject, platform Applications, app ApplicationSet
  bootstrap/             # secrets that exist before Argo CD can decrypt (people-only SOPS)
  platform/<component>/  # Helm values + manifests: longhorn, cert-manager, external-dns, traefik,
                         # argocd, monitoring (rules, Alertmanager peer), alloy, blackbox, kyverno, trivy-operator, reloader,
                         # descheduler, headlamp, oauth2-proxy, etcd-backup; routes; *.sops.yaml platform secrets
  components/            # Kustomize components shared by the apps (default-deny-ingress, keep-volumes, reload-on-change, fast-failover)
  apps/<app>/            # the app's manifests + kustomization.yaml + encrypted secrets
  apps/homepage/config/  # dashboard config (configMapGenerator)
  _sunset/<app>/         # retired apps, never deployed (see _sunset/README.md)
  deploy.sh, apps.sh, secret.sh, restore-drill.sh, move-from-docker.sh, sso-clients.sh, pve-token.sh, pbs-token.sh
```

Each `kustomization.yaml` says *why* every patch exists. The patches fall into a few kinds:

| Patch | Why |
|---|---|
| Hostname → live Docker name + `.talos` | k3s names had drifted (`files.` vs `file.`, `ha.` vs `home-assistant.`, `pocket-id.` vs `pocket.`). The live Docker name means a cutover only drops `.talos` |
| `tls: {}` | Traefik's default cert (Let's Encrypt wildcard) instead of per-namespace secrets + Reflector |
| NFS PV deleted, PVC → Longhorn | **Production TrueNAS shares (10.10.40.5) are never mounted by the lab**. paperless deletes from its consume folder, and two instances on one data dir would corrupt it. The exception is an app moved from Docker ([runbook 11.7](../../../docs/9-talos/11-Apps.md#117-move-an-app-from-docker)), whose Docker container is stopped: RomM (`apps/romm/README.md`) |
| PVC capped at 5 Gi | Lab disks; data is empty |
| `enableServiceLinks: false` on every workload | Legacy `FOO_PORT=tcp://…` env vars crashed searxng and semaphore; immich reads `IMMICH_PORT` too |
| Image pins | **Newer** of production (Docker) and the base manifest, so a Docker data import is never a downgrade |
| Privileged namespace | none of the apps since 2026-12-12 (home-assistant and tube-archivist retired); Talos enforces `baseline` Pod Security by default |

## Results (2026-10-20)

Memory is the measured working set of a fresh instance (all pods, `kubectl top`). Real data and background jobs (Immich ML, OCR, indexing) will use more.

| App | URL (`*.talos.hughboi.cc`) | Memory | Notes |
|---|---|---|---|
| Homepage | home | 86 Mi | Talos dashboard (below) |
| oauth2-proxy | Pocket ID login in front of Prometheus, Longhorn, Hubble, Headlamp (`auth.talos.hughboi.cc`); Argo CD uses Pocket ID directly. [runbook 15](../../../docs/9-talos/15-SSO.md) |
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
| Storage exporters | (metrics) | – | PBS, Synology (SNMPv3), TrueNAS (Graphite push on 10.10.30.73); [runbook 10.7](../../../docs/9-talos/10-Observability.md#107-storage-dashboards) |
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

## Platform

| Component | What it does here |
|---|---|
| Longhorn | Default StorageClass, 2 replicas, dedicated 100 GB disk per worker (`/var/mnt/longhorn`). Over-provisioning 400% (lab). **Backups**: every volume daily at 09:00 UTC to TrueNAS NFS (`nfs://10.10.40.5:/mnt/The Archive/talos`), 7 kept (`platform/longhorn/recurring-jobs.yaml`), through the nodes' VLAN 40 card (`net1`); only Longhorn's pods may reach that network (`platform/network/storage-vlan-egress.yaml`). The daily PBS backup of the Talos VMs is a second copy. Weekly filesystem trim still runs. `restore-drill.sh` proves a backup restores byte-for-byte |
| cert-manager | Let's Encrypt **wildcard `*.talos.hughboi.cc`** via Cloudflare DNS-01 → Traefik's default cert. DNS-01 checks use public resolvers (split-horizon) |
| ExternalDNS | Publishes `*.talos.hughboi.cc → 10.10.30.71` into BIND9 via RFC 2136/TSIG, owns only its own records |
| Traefik | `10.10.30.71`, 3 replicas (one per worker, `externalTrafficPolicy: Local`) + PDB |
| Failover | Every app's pods leave an unreachable node after 60 s instead of 300 (`components/fast-failover`); with Longhorn's node-down policy an app is back on another worker in about 2 minutes. Homepage runs two copies on different workers with a PodDisruptionBudget, so it doesn't go down at all; the other apps keep their data on one volume and stay single (#215) |
| Reloader | Restarts an app's workloads when a Secret or ConfigMap they use changes, for the apps with the `components/reload-on-change` component (every app with SOPS secrets), so a secret changed in git reaches the pods by itself (runbook 8.4) |
| Descheduler | Every 15 min: rebalances by **real** usage (metrics-server), max 5 moves/node/run, respects PDBs |
| Argo CD | GitOps layer in `argocd/` (root app → platform + every app folder); **live since 2026-10-21** (`deploy.sh`): every app auto-syncs with prune + self-heal, except `cilium` (manual) |
| kube-prometheus-stack | Prometheus + Alertmanager (its Grafana was retired 2026-12-16). Metrics are also pushed to the central Prometheus (monitor VM); the Alertmanager is the HA peer of the central one and uses its config file: every alert → ntfy topic `talos-alerts` (anonymous publish, no token), warning and critical also → Discord; Watchdog → healthchecks.io dead man's switch. Loki + Alloy for logs; the uptime checks run on dock-prod (runbook 10) |
| etcd backup | CronJob in `kube-system`: nightly snapshot to the same TrueNAS share, 14 days kept, age-encrypted (`platform/etcd-backup/`) |
| oauth2-proxy | Pocket ID login in front of Prometheus, Longhorn, Hubble and Headlamp (runbook 15) |
| Pyrra | SLOs as code (`platform/pyrra/slos/`): targets for Gitea, ntfy, Immich and DNS, measured by the cluster's blackbox probes; burn-rate alerts and the page https://pyrra.hughboi.cc (runbook 19) |
| Kyverno | Policy as code (`platform/kyverno/policies/`), audit mode: reports what breaks a policy, blocks nothing. Results in Grafana, Talos / Kyverno policies, through Policy Reporter (runbook 18) |
| Tetragon | Runtime security, watching only: an eBPF agent per node (kube-system) exports every shell or network tool started in an app container to the central Loki, and `ShellInAppContainer` alerts (runbook 21) |
| Trivy Operator | Scans every running image daily for vulnerabilities that have a fix and for secrets baked in, and every workload and role for misconfigurations; one Trivy server holds the database, scan jobs authenticate with a token. Results: Grafana, Talos / Trivy vulnerabilities; alert when a fixable critical stays a week (runbook 20) |
| Homepage | Same services as Docker in even four-across groups; colour-coded node tiles; one status dot per card, CPU/memory in a bubble on hover; type anywhere to search |

**Why the descheduler:** Kubernetes decides placement once, when a pod is created, and never moves running pods. After a node drain, every pod lands on the remaining node and stays there. The descheduler evicts pods that policy says belong elsewhere and lets the scheduler place them again. The chart protects pods with PVCs by default (right for node-local disks); Longhorn volumes reattach anywhere, so that protection is lifted here.

## Lessons from this round

- **N+1 capacity.** With two workers at ~75%, draining one put everything on the other: 98% CPU, probe timeouts, restarts. Deploying Immich on top of an 85%-full node triggered the kernel OOM killer and the node went NotReady. Rolling maintenance needs a spare node's worth of headroom.
- **No automatic rebalancing** (see above).
- **Topology spread + tainted control planes.** Without `nodeTaintsPolicy: Honor`, the control planes count as empty domains and the second Traefik replica never schedules.
- **`kubectl apply` of a bare Namespace strips labels** set elsewhere (it removed `privileged` from home-assistant). `deploy.sh` only creates missing namespaces; labels belong in the Namespace manifests.
- **Longhorn rebuilds 5 replicas per node at a time.** After a node returns, wait for every volume to be `healthy` before touching the next node (the first lab's `resize-vm.sh`, now `talos/_sunset/lab-pve-srv-1/scripts/resize-vm.sh`, did this).
- **Docker → Kubernetes gotchas** cover most of the table above: volume ownership (`fsGroup`), service-link env vars, entrypoint vs `command`, probes against auth-protected endpoints, Host header checks.

## Migrating an app from Docker

See [runbook 11.7](../../../docs/9-talos/11-Apps.md#117-move-an-app-from-docker).

## Tear down

```bash
for a in $(cd apps/kubernetes/talos/apps && ls); do kubectl delete ns $a --wait=false; done
helm -n monitoring uninstall kube-prometheus-stack; helm -n argocd uninstall argocd
helm -n traefik uninstall traefik      # ExternalDNS then removes *.talos.hughboi.cc from BIND9
sleep 90; helm -n external-dns uninstall external-dns
helm -n kube-system uninstall descheduler; helm -n cert-manager uninstall cert-manager
```

Uninstall Traefik **before** ExternalDNS, so the DNS record is cleaned up rather than left behind.
