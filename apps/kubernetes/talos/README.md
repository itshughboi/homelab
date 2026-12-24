---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# The Talos cluster: platform and apps

Everything that runs on the Kubernetes cluster (three control planes and three workers on the mini PCs). Argo CD deploys this folder from git ([chapter 9](../../../docs/9-talos/09-GitOps-ArgoCD.md)): merge, and it is live about three minutes later. The runbook: [docs/9-talos](../../../docs/9-talos/index.md).

| I want to | Do |
|---|---|
| Change an app | Edit its folder in `apps/`, merge |
| Add an app | A folder in `apps/`: [chapter 11.4](../../../docs/9-talos/11-Apps.md#114-add-an-app) |
| Add or change a secret | `apps/kubernetes/talos/secret.sh put apps/<app> <app> <app>-env KEY`, merge ([chapter 8](../../../docs/9-talos/08-Secrets-SOPS.md)) |
| Retire an app | [Chapter 11.6](../../../docs/9-talos/11-Apps.md#116-retire-an-app-sunset) |
| Prove a volume's backup restores | `apps/kubernetes/talos/restore-drill.sh` ([chapter 6](../../../docs/9-talos/06-Storage-Longhorn.md)) |
| Deploy without Argo CD (break-glass) | `apps/kubernetes/talos/deploy.sh --direct`, or `apps/kubernetes/talos/apps.sh mealie romm` for some apps |
| Build the cluster's apps from nothing | `apps/kubernetes/talos/deploy.sh` ([chapter 3](../../../docs/9-talos/03-Bootstrap-GitOps.md)) |

The scripts need `source talos/lab/env.sh` first.

## Apps

| App | What | Address | Sign-in |
|---|---|---|---|
| [adguard](apps/adguard/README.md) | Ad-blocking DNS | https://adguard.hughboi.cc | Pocket ID |
| [atuin](apps/atuin/README.md) | Shell history sync | https://atuin.hughboi.cc | Own |
| [ezbookkeeping](apps/ezbookkeeping/README.md) | Bookkeeping | https://bookkeeping.hughboi.cc | Own |
| [fasten-health](apps/fasten-health/README.md) | Health records | https://fastenhealth.hughboi.cc | Own |
| [freshrss](apps/freshrss/README.md) | RSS reader | https://freshrss.hughboi.cc | Own |
| [grimmory](apps/grimmory/README.md) | Books | https://grimmory.hughboi.cc | Pocket ID |
| [music](apps/music/README.md) | Live shows (Encore) | https://music.hughboi.cc (after the cutover) | Pocket ID |
| [hoarder](apps/hoarder/README.md) | Bookmarks (Karakeep) | https://hoarder.hughboi.cc | Pocket ID |
| [homepage](apps/homepage/README.md) | Start page | https://home.hughboi.cc | Pocket ID |
| [mealie](apps/mealie/README.md) | Recipes | https://mealie.hughboi.cc | Pocket ID |
| [liftr](apps/liftr/README.md) | Workout and body-weight log | https://liftr.hughboi.cc | Pocket ID |
| [paperless-ngx](apps/paperless-ngx/README.md) | Documents | https://paperless.hughboi.cc | Own |
| [romm](apps/romm/README.md) | Games and saves | https://romm.hughboi.cc | Own |
| [searxng](apps/searxng/README.md) | Web search | https://search.hughboi.cc | None |
| [setbook](apps/setbook/README.md) | Concert diary | https://setbook.hughboi.cc | Pocket ID |
| [setbook staging](apps/setbook-staging/README.md) | The next release of setbook, with its own database | https://setbook-staging.hughboi.cc | Pocket ID |
| [storage-exporters](apps/storage-exporters/README.md) | Storage numbers for Prometheus | – | – |
| [wallos](apps/wallos/README.md) | Subscription tracker | https://wallos.hughboi.cc | Own |
| [syncthing](apps/syncthing/README.md) | File sync, unused | https://syncthing.hughboi.cc | Pocket ID |

All of them together use about 3.4 GiB of memory (2026-12-19), the platform about 5 GiB more. Nothing is parked. Retired apps: [_sunset](_sunset/README.md).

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

Each `kustomization.yaml` says *why* every patch exists. The patches fall into a few kinds (what broke when the apps first ran here, and why each exists: [history](../../../docs/history/2026-10-20-first-talos-lab.md)):

| Patch | Why |
|---|---|
| Hostname → live Docker name + `.talos` | k3s names had drifted (`files.` vs `file.`, `ha.` vs `home-assistant.`, `pocket-id.` vs `pocket.`). The live Docker name means a cutover only drops `.talos` |
| `tls: {}` | Traefik's default cert (Let's Encrypt wildcard) instead of per-namespace secrets + Reflector |
| NFS PV deleted, PVC → Longhorn | **Production TrueNAS shares (10.10.40.5) are never mounted by the lab**. paperless deletes from its consume folder, and two instances on one data dir would corrupt it. The exception is an app moved from Docker ([runbook 11.7](../../../docs/9-talos/11-Apps.md#117-move-an-app-from-docker)), whose Docker container is stopped: RomM (`apps/romm/README.md`) |
| PVC capped at 5 Gi | Lab disks; data is empty |
| `enableServiceLinks: false` on every workload | Legacy `FOO_PORT=tcp://…` env vars crashed searxng and semaphore; immich reads `IMMICH_PORT` too |
| Image pins | **Newer** of production (Docker) and the base manifest, so a Docker data import is never a downgrade |
| Privileged namespace | none of the apps since 2026-12-12 (home-assistant and tube-archivist retired); Talos enforces `baseline` Pod Security by default |

## Platform

One line each, with links to the chapters: [platform/README.md](platform/README.md). The choices behind them:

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
