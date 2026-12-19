---
tags: [area/talos, type/guide]
---

# 11. Applications

Every self-hosted app has a folder `apps/kubernetes/talos/apps/<app>/`. Argo CD's ApplicationSet turns each folder into an Application named `<app>`, deployed to namespace `<app>` (chapter 9). By hand: `kustomize build --enable-alpha-plugins --enable-exec apps/kubernetes/talos/apps/<app> | kubectl apply -f -`.

The per-app results (memory use, URLs, what was broken and how it was fixed) are in [apps/kubernetes/talos/README.md](../../apps/kubernetes/talos/README.md).

## 11.1 Anatomy of an app folder

Example: Vaultwarden as it ran on the cluster (sunset 2026-10-22, now in `apps/kubernetes/talos/_sunset/vaultwarden/`; the layout is the same for every app).

```text
apps/kubernetes/talos/apps/vaultwarden/
├── kustomization.yaml          # lists the files below, plus patches and generators
├── namespace.yaml
├── deployment.yaml             # the app (StatefulSet for some)
├── service.yaml
├── ingressroute.yaml           # https://vaultwarden.talos.hughboi.cc
├── pvc.yaml                    # Longhorn volume
├── vaultwarden-env.sops.yaml   # encrypted Secret (passwords, keys)
└── ksops.yaml                  # decrypts *.sops.yaml at build time (chapter 8)
```

A minimal `kustomization.yaml`:

```yaml
apiVersion: kustomize.config.k8s.io/v1beta1
kind: Kustomization
namespace: vaultwarden
resources:
  - namespace.yaml
  - pvc.yaml
  - deployment.yaml
  - service.yaml
  - ingressroute.yaml
patches:
  - target: {kind: Deployment}
    patch: |-
      - op: add
        path: /spec/template/spec/enableServiceLinks
        value: false
generators:
  - ksops.yaml
```

## 11.2 Conventions (and why)

| Convention | Why |
|---|---|
| Hostname `<live-docker-name>.talos.hughboi.cc` | Never shadows production `*.hughboi.cc`; a cutover only drops `.talos` |
| IngressRoute `tls: {}` | Traefik's default certificate (the wildcard); no per-namespace certificates |
| Longhorn PVCs, 5 Gi cap (lab) | **Production TrueNAS shares are never mounted by the lab**: two instances on one data directory corrupt it |
| `enableServiceLinks: false` on every workload | Kubernetes injects `FOO_PORT=tcp://…` variables for every Service; apps that read `*_PORT` (searxng, semaphore, immich) crash |
| Postgres `PGDATA=/var/lib/postgresql/data/pgdata` | A fresh volume has `lost+found` at its root; `initdb` refuses a non-empty directory |
| Pod `fsGroup` (+ `fsGroupChangePolicy: OnRootMismatch`) for non-root images | Block volumes are root-owned (Docker bind mounts hid this) |
| `args:` (not `command:`) when adding flags | `command` replaces the image's entrypoint (ntfy: `exec: "serve": not found`) |
| Probes against unauthenticated endpoints, with the right `Host` header | Auth-protected health URLs return 401/403; Django checks `Host` |
| Image tag ≥ production's | A data import from Docker must never be a downgrade |
| Database sidecars: CPU limit 1 core | Tighter limits throttled them on bursts (checkpoints, vacuum) |
| Namespaces that need host access: `pod-security.kubernetes.io/enforce: privileged` | Talos enforces `baseline` (no app needs it since home-assistant and tube-archivist were retired; the platform's longhorn-system and monitoring do) |
| Telemetry off | e.g. Pocket ID `ANALYTICS_DISABLED=true` |

## 11.3 Network isolation (default-deny)

Every app namespace (except Home Assistant, below) includes the Kustomize component `components/default-deny-ingress`. Nothing may connect to an app's pods except:

| From | Why |
|---|---|
| The app's own namespace | App ↔ its database, cache, workers |
| `traefik` | All web traffic |
| `monitoring` | Prometheus scrapes, blackbox checks |
| `homepage` | Homepage's status checks and widgets |

Egress stays open. App-specific exceptions live next to the app:

- `adguard/networkpolicy-lan.yaml`, `syncthing/networkpolicy-lan.yaml`: **CiliumNetworkPolicies** for LAN clients reaching their LoadBalancer IPs. Depending on which node announces the IP, Cilium sees the client either as `world` (IP kept) or as that node (`remote-node`/`host`, after SNAT), and a Kubernetes `ipBlock` only matches `world`, so these use `fromEntities`, limited to the service ports.
- **Home Assistant** runs with `hostNetwork`, which NetworkPolicies don't apply to, and reaches its Postgres from the host network, so its namespace isn't default-deny (its own policy documents intent only).

Each app's `kustomization.yaml` sets `namespace: <app>`: the component's policies carry no namespace of their own, and without it they land in `default` (that happened once; Argo CD would place them correctly, a plain `kubectl apply` doesn't).

Test from inside the cluster (`000` = blocked):

```bash
kubectl -n homepage run t --image=curlimages/curl:8.23.0 --restart=Never --rm -i --quiet -- \
  curl -s -o /dev/null -m 5 -w '%{http_code}\n' http://mealie.mealie.svc.cluster.local:9000   # 200
kubectl -n searxng run t --image=curlimages/curl:8.23.0 --restart=Never --rm -i --quiet -- \
  curl -s -o /dev/null -m 5 -w '%{http_code}\n' http://mealie.mealie.svc.cluster.local:9000   # 000
```

Hubble shows what's denied: `hubble observe --verdict DROPPED` (drop reason `POLICY_DENIED`).

## 11.4 Add an app

1. Create `apps/kubernetes/talos/apps/<app>/` with the files above (including `namespace: <app>`, the `default-deny-ingress` component and, if it has volume claims, the `keep-volumes` component, which stops Argo CD pruning a claim and with it the data; `fast-failover`, so it leaves a dead node in 60 s; and `reload-on-change` if it has SOPS secrets). Start from a similar app. Give the container a restricted security context unless it can't run that way:

   ```yaml
   securityContext:
     runAsNonRoot: true
     allowPrivilegeEscalation: false
     capabilities: {drop: [ALL]}
     seccompProfile: {type: RuntimeDefault}
   ```

2. Secrets: `secret.sh put apps/<app> <app> <app>-env KEY1 KEY2` (or chapter 8 by hand). That also writes `ksops.yaml` and the `generators:` entry.
3. Build it locally and read the output: `kustomize build --enable-alpha-plugins --enable-exec apps/kubernetes/talos/apps/<app>`.
4. Uptime check: add the URL to `apps/docker/monitoring/prometheus/uptime-targets.yaml` (group *Talos apps*; the checks run outside the cluster since 2026-10-22, on the monitor VM since 2026-12-07).
5. Dashboard tile: `apps/kubernetes/talos/apps/homepage/config/services.yaml`.
6. Commit, PR, merge. Argo CD creates the Application. *Verify:* Synced + Healthy, the URL loads, the uptime check is green.

## 11.5 Park an app (stop it, keep its data)

Scaling by hand doesn't stick: Argo CD puts git's replica count back. Park it **in git**: append to its `kustomization.yaml`:

```yaml
# PARKED to free lab memory: Argo CD keeps these at 0. Delete this block to run the app again
# (and re-add its URL to apps/docker/monitoring/prometheus/uptime-targets.yaml). Volumes are kept while parked.
replicas:
  - name: paperless-webserver
    count: 0
```

List every Deployment/StatefulSet of the app. Comment out its uptime check (else it alerts). **Detached volumes are skipped by the nightly backup**: back up first if the data matters.

Parked now: none (no app's `kustomization.yaml` has a `replicas:` block). Hoarder and paperless-ngx were parked on the first lab's two 8 GiB workers; their manifests run one replica again and their URLs are in the uptime checks. Tube Archivist was retired from the cluster on 2026-12-12 (`_sunset/tube-archivist`).

## 11.6 Retire an app (sunset)

1. Back up anything you might want (Longhorn UI → volume → *Create Backup*).
2. `git mv apps/kubernetes/talos/apps/<app> apps/kubernetes/talos/_sunset/<app>` and add a row to `_sunset/README.md` (date, why, replacement).
3. Remove its uptime check and Homepage tile. Commit and merge.

4. After the merge, Argo CD removes the Application but **keeps the namespace and volumes** (`preserveResourcesOnDeletion` on the ApplicationSet). Delete them when you're sure: `kubectl delete namespace <app>` (this deletes the PVCs; step 1 is why that's safe).

Sunset so far (the reasons are in [`apps/kubernetes/talos/_sunset/README.md`](../../apps/kubernetes/talos/_sunset/README.md)): gatus (replaced by uptime checks + Grafana), change-detection (unused), jellyfin, immich and vaultwarden (the Docker copies are the real ones), mailrise and n8n (retired everywhere), semaphore (the real one is on Athena), file-browser (replaced by FileBrowser Quantum on Docker), prometheus-pve-exporter and the in-cluster uptime checks (both moved to the central stack on the monitor VM). The folder keeps their last working manifests; `git mv` back revives them.

## 11.7 Move an app from Docker

Three steps, so that nothing ever writes to a volume while its data is copied and Argo CD never starts the app halfway. `move-from-docker.sh` (in `apps/kubernetes/talos`) does the middle one. Moved this way so far: SearXNG, Karakeep, FreshRSS, Mealie, Fasten Health, Paperless (RomM was moved by hand before the script existed).

1. **Prepare** (a pull request): the production hostname beside the `.talos` one in the IngressRoute, a `Certificate` for it (Traefik's default certificate only covers `*.talos.hughboi.cc`), an image at least as new as Docker's so the app migrates its data forward, the same secrets as Docker where the data or the sign-in depends on them (`secret.sh from-docker <docker-app> <dir> <namespace> <name>` copies them over without showing them), and the app parked (`replicas` with `count: 0` in its kustomization). Add the app to the table at the top of `move-from-docker.sh`. Merge it and wait for Argo CD to stop the app.
2. **Move the data:** `apps/kubernetes/talos/move-from-docker.sh <app>` shows what would be copied; with `--apply` it stops the Docker containers, backs their data up on dock-prod (`/home/hughboi/backups/<app>/`), deletes the test install's files in the Talos volumes, copies the Docker data in and compares both sides with a checksum over every file. It stops with an error if they differ.
3. **Cut over** (a second pull request): the `replicas` block removed, and the name's record in `network/dns/hughboi.cc.tsv` pointing at the cluster's Traefik (10.10.30.71). Merging it starts the app on the moved data and changes DNS (applied on merge; a record lives five minutes).

To know:

- Run it on Athena, not on a laptop: the data then goes from dock-prod to the cluster inside the lab. `ssh -t athena 'cd ~/homelab && source talos/lab/env.sh && apps/kubernetes/talos/move-from-docker.sh <app> --apply'` (Athena has the tools, the credentials and `ssh dock-prod` from `ansible/playbooks/ubuntu/cluster-access`). From a laptop every byte crosses its link twice, and a weak one resets connections mid-copy (the Paperless move, 2026-12-14).
- Volumes are copied as files. A database server is not: `move-from-docker.sh` dumps it from the running Docker server (the dump stays on dock-prod as a backup), loads it into a temporary pod made from the Talos database deployment's own pod template, on that deployment's emptied volume so the server sets itself up with the passwords in the Talos Secret, and compares the row count of every table on both sides. The Docker database is stopped only after they match. Independent of storage format and version. Postgres (Paperless), MySQL (ezBookkeeping) and MariaDB (Grimmory); the app and its database are both parked for the move.
- Paperless keeps its documents on TrueNAS, not Longhorn (`apps/kubernetes/talos/apps/paperless-ngx/storage.yaml`): its dataset, service user and share come from `storage/truenas` and are made with the TrueNAS scripts before the copy.
- Media that already lives on TrueNAS (Jellyfin, Immich library) is not copied: the same share is mounted.
- Back out before step 3: `ssh dock-prod docker start <containers>` (the script prints the line). After step 3: revert the cutover change, then the same.
- The Docker containers are stopped, not removed, and their volumes and the backup stay. Retire the Docker folder (to `apps/docker/_sunset`) once the app has run cleanly on Talos for a while.

## 11.8 Homepage

https://home.hughboi.cc: the same groups and icons as the Docker dashboard, plus live Kubernetes status (pods, CPU, memory per service) and Longhorn/cluster widgets. Config: `apps/homepage/config/*.yaml` (a ConfigMap generated by its kustomization; a change rolls the pod). The *Uptime* tile opens the Grafana Uptime dashboard.

How to read it:

- **Top bar**: one tile per node, coloured by role in muted tones (cluster slate, control planes blue, workers sand): name, CPU % and free memory, each with a bar; then Longhorn in sage: one tile per worker disk (`w1 disk` to `w3 disk`) and one for the pool (`longhorn`), free and total. In a half-width window or on a phone the tiles become an even 3-across grid. Since 2026-11-14 `custom.js` draws all of this as one matrix panel (nodes as columns, CPU / MEM / DISK as rows; `candidates/d-matrix`); the tiles stay configured as the fallback if the script fails.
- **Click a top-bar tile** to open its Grafana dashboard: `cluster` → Kubernetes / Compute Resources / Cluster, `cp1`…`w3` → Node Exporter / Nodes for that node; the Longhorn tiles open Longhorn's UI (`custom.js`; node IPs are listed there, update them when the cluster moves).
- **Kubernetes group**: Argo CD, Headlamp, and two health tiles from Prometheus (`prometheusmetric` widget): cert-manager (certificates ready, days to the next expiry) and ExternalDNS (time since its last sync to BIND, record count). Traefik and Cilium have no tiles: no UI, and the page loading proves they work.
- **Docker badge**: a small whale left of the status dot = that service runs on Docker (dock-prod or Athena), not the cluster. Pure CSS in `custom.css`: any tile linking to `*.hughboi.cc` (not `*.talos.hughboi.cc`) gets it, so new Docker tiles need nothing extra.
- **Bookmarks**: hidden in a side panel. The *Bookmarks* button (bottom right) opens it; Esc or a click outside closes it. `custom.js` adds the button; `custom.css` turns Homepage's own bookmarks block into the panel. The colours are only in `custom.css`; the data comes from the `kubernetes` and `longhorn` widgets.
- **Search**: there's no search box. Start typing anywhere on the page: it finds services by name or description, and Enter with no match searches SearXNG (`quicklaunch` in `settings.yaml`).
- **Layout ("Bento", live since 2026-10-22)**: every group is a rounded panel in one grid, each with a coloured dot. Wide screen: **Proxmox** (one tile per host, pve-srv-1 to 4, with VMs/CPU/memory and temperatures) next to **Storage** (Longhorn: used %, free, healthy/degraded volumes; TrueNAS: pools online, pool issues, uptime, free RAM; Synology: volume used %, free, temperature, healthy disks; all from Prometheus, runbook 10.7), then the six app groups three across with tiles two across inside each panel. Below 1500 px the hardware panels go full width and the apps two across; on a phone one column. The CSS is the "Bento" section at the end of `custom.css`; the previous look and other designs are in `apps/kubernetes/talos/apps/homepage/candidates/` (try any with `preview.sh`, revert by copying `0-classic/custom.css`). Homepage serves a pre-built page and rebuilds it when it notices the config changed; if a layout change doesn't show after a deploy, click the refresh icon bottom right (or open `/api/revalidate` once).
- **Hoarder and Paperless-ngx** (and Tube Archivist, Docker only): the Talos copies have no tiles of their own. Their tiles point at production on Docker (whale badge), like Immich and Jellyfin. The *Parked* group was retired 2026-10-22; to show a Talos copy, add a tile with its `*.talos.hughboi.cc` URL. No calendar on Talos: its secret has no calendar URLs (how to add them: comment at the end of `services.yaml`).
- **One dot per card.** Green = the app answers its in-cluster HTTP check (`siteMonitor`). Cards with no web UI (Traefik, Cilium, cert-manager, ExternalDNS) show the pod status instead. Homepage would draw both dots; `custom.css` hides the pod dot when a card has an HTTP check.
- **Hover a card** for its CPU and memory (the pods matched by `app`/`podSelector`), and pve-srv-1 for its VMs/CPU/memory. Homepage still collects the stats on every card (`showStats: true`); the CSS turns them into a bubble instead of a row on each card.
- **pve-srv-2/3/4** (the mini-PC Proxmox cluster the Talos VMs run on) each have a `siteMonitor` and widgets like pve-srv-1. They are a separate Proxmox installation, so they use their own read-only token (`pve-token.sh homepage-minipc`), and all three widgets ask one host's API (pve-srv-4). A check against a host that is frozen or off waits for its timeout: if the page gets slow while a mini PC is down, that is why.

Previewing a change: Argo CD self-heals the `homepage` app, so anything applied by hand is reverted within seconds. Merge the PR (Argo CD rolls the pod within ~3 minutes), or run a throwaway pod beside it from your branch's `config/` (same image, `homepage` service account and secret, a ConfigMap of the folder) and `kubectl port-forward` to it. Argo CD doesn't touch objects it didn't create. Delete both afterwards.

Speed: the page used to load a 4K background photo from the internet and blur it behind every card (`backdrop-filter`), the most expensive thing for a browser to paint. The background is now a CSS gradient and nothing is blurred.

`custom.css` targets Homepage's class names (`service-tags`, `service-stats`, `service-container`); check it still works after an image bump.

The Proxmox host stats use a read-only API token (`PVEAuditor`, `api@pam!homepage-talos`, made 2026-10-21) in `homepage-env.sops.yaml` (`HOMEPAGE_VAR_PROXMOX_USERNAME` = `api@pam!<token-id>`, `HOMEPAGE_VAR_PROXMOX_PASSWORD` = the token secret). Create one per dashboard so each can be revoked alone: `apps/kubernetes/talos/pve-token.sh homepage` (from your Mac: creates the token on pve-srv-1 and writes it into the SOPS file; `--rotate` replaces it; `pve-token.sh homepage-minipc` does the same for `homepage@pve!talos` on the mini-PC cluster). By hand: `pveum user token add api@pam homepage-talos --privsep 1`, then `pveum acl modify / --tokens 'api@pam!homepage-talos' --roles PVEAuditor` on pve-srv-1, and put the values in the Secret with `secret.sh edit`. The Proxmox exporter no longer runs in the cluster (central stack since 2026-11-27, on the monitor VM since 2026-12-07); its tokens come from `scripts/pve-monitor-token.sh`.

Next: [12 · Operations](12-Operations.md)
