# 6. Docker

> **Route: Docker** (production: the services you use day to day run here). The other route is
> [Talos](../9-talos/index.md) (k3s was never built: [retired](../_sunset/7-k3s/index.md)); which to
> use for what: [Deployment routes](../Deployment-Routes.md).

Docker services split across two hosts: **Athena** (management stack) and **dock-prod** (production
services). Both are VMs on pve-srv-1. Athena was cloned from an old template and **dock-prod was installed by hand**; both are imported into OpenTofu (`opentofu/vms/imported.tf`), which manages their size and network but can't rebuild them (rebuilding dock-prod from the template is Roadmap Phase 3).

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 5 (Athena)**, **Phase 6 (the monitor and runner VMs)** and **Phase 7 (dock-prod)**: after storage (Phase 4); before Talos (Phase 9).

> ▸ **Deploying a change:** merge the PR. A change under `apps/docker/<service>/` deploys itself
> through Semaphore: [Deploy on merge](Deploy-On-Merge.md).

---

## Hardening TODO (from the per-app audit)

`apps/docker/` is live production: apply these in code and merge (the merge deploys,
[Deploy on merge](Deploy-On-Merge.md)). The overall stack is strong (pinned images,
`no-new-privileges`, capped Loki logging).

**Done**
- [x] Every service resolves through BIND9 on Athena (`10.10.10.8`), not the dead `10.10.10.9`.
- [x] **bind9** off the `_beta` tag: `ubuntu/bind9:9.20-26.04_stable`, pinned by digest.
- [x] **glances** no longer privileged (`pid: host` + `no-new-privileges`, tested 2026-10-21).
- [x] **vaultwarden** `SIGNUPS_ALLOWED=false`; no `apparmor:unconfined` any more.
- [x] **gitea runner** scoped to this repo (2026-10-22).

**Open**
- [ ] **mem_limit** on the memory-heavy apps (`jellyfin`, `immich`, `home-assistant`), so one OOM
  can't take its neighbours down.
- [ ] **alloy-dock-prod** runs two `privileged: true` containers, cAdvisor and the Intel GPU exporter (and the monitor VM's and Athena's cAdvisor are privileged too): scope them down.
- [ ] **gitea runner** still mounts `docker.sock` read-write (= root on its host, audit **C3**). Since 2026-12-03 that host is its own VM (`runner`), which holds no repo checkout, SOPS key or SSH key; jobs themselves get no socket. Left: require PR approval for first-time contributors.
- [ ] **vaultwarden** is publicly reachable and holds everything (audit **H4**): Pocket ID
  forward-auth in front + IP-restrict `/admin`.

> [!NOTE] TODO(owner): paths. The audit asked to standardize on `${CODE_ROOT}`/`${DATA_ROOT}`; the
> later 2026-07 audit retired that convention ([_sunset/Global-File-Paths.md](_sunset/Global-File-Paths.md))
> in favour of real, hardcoded paths. Confirm the hardcoded-path rule stands, then drop this item.

AdGuard: the Docker AdGuard on dock-prod is the production one (which networks ask it is in `network/unifi/dhcp.tsv`). A second AdGuard runs on the
Talos lab (DNS on LoadBalancer `10.10.30.70`, web UI behind the Pocket ID login, [9-talos/02](../9-talos/02-Build-From-Code.md#address-plan-vlan-30-101030024)).

---

## The Docker Hosts

| Host | IP | Purpose |
| --- | --- | --- |
| Athena | 10.10.10.8 | Management: **Gitea, Semaphore, Bind9** |
| dock-prod | 10.10.10.10 | Production: **Traefik** + everything user-facing (AdGuard, Vaultwarden, ntfy, apps) |
| monitor | 10.10.10.12 | **Central monitoring**: Prometheus, Alertmanager, Grafana, Loki (since 2026-12-07; [below](#monitor--central-monitoring)) |
| runner | 10.10.10.11 | The Gitea Actions runner (`hermes`) only |

Athena runs first (BUILD Phase 5) because dock-prod depends on Athena's DNS and Git server. Once Semaphore is running on Athena, all remaining service startups can be triggered from the Semaphore UI.

> Traefik (the reverse proxy for `*.hughboi.cc`) runs **only on dock-prod** — it fronts the
> Athena-hosted services (Gitea, Semaphore) over the network. Athena itself does not run Traefik.
>
> **How this actually works:** Traefik's Docker-label routing (`traefik.http.routers.*` labels)
> only discovers containers on the *same host* as Traefik — it can't see across hosts. So
> Athena-hosted services are **not** labeled; they publish their ports directly
> (`gitea: ports: ["3000:3000"]`) and get a **static route** in Traefik's file provider instead:
> [`apps/docker/traefik/data/config.yaml`](../../apps/docker/traefik/data/config.yaml) has a
> hand-written `http.routers`/`http.services` block pointing at `10.10.10.8:<port>` for each one.
> If you add a new Athena-hosted service that needs a `*.hughboi.cc` hostname, it goes there,
> not in that service's own compose labels — Docker labels on an Athena compose file are silently
> inert since Traefik never sees them.
>
> **Why the zone file points Gitea/Semaphore at dock-prod's IP, not Athena's:** it's tempting to
> point `gitea.hughboi.cc` straight at `10.10.10.8` (where Gitea actually runs) — that works for
> public clients (Traefik on dock-prod is the only thing they can reach anyway) but breaks for
> Tailscale/VPN clients, which get direct subnet-router access to the `10.10.10.0/24` VLAN and
> would connect straight to Athena on 443, where nothing listens (`Connection refused`) — Traefik
> never gets a chance to proxy the request. Pointing the DNS record at **dock-prod's IP instead**
> (`10.10.10.10`, where Traefik actually listens on 443) fixes this for every client uniformly —
> LAN, VPN, and public all hit Traefik first, which then proxies to Athena over the LAN via the
> static route in [`apps/docker/traefik/data/config.yaml`](../../apps/docker/traefik/data/config.yaml).
> IP:port (`http://10.10.10.8:3000` / `:3001`) still works as a fallback if Traefik itself is ever
> down — it just isn't required day-to-day anymore.

---

## Important Rules

> [!IMPORTANT]
> **`apps/docker/` is live production.** Every compose file in that folder is running on dock-prod. Read it for reference — do not modify files here without explicit intent.

**Traefik binding:** Traefik on dock-prod is explicitly bound to `10.10.10.10`, not `0.0.0.0`. This is intentional — prevents Docker from publishing ports to the wrong interface or bypassing the VLAN firewall.

**Docker and iptables:** Docker bypasses iptables by default. For host-level restrictions, use the `DOCKER-USER` chain. Never use `--network=host` unless it's the only option (Bind9 on Athena is the deliberate exception).

**Storage backplane (VLAN 40):** dock-prod has a second NIC on VLAN 40 at `10.10.40.10` (no gateway, MTU 9000) for NFS to TrueNAS (`10.10.40.5`) over jumbo frames. Its mounts still use `10.10.10.5` today ([NFS-Client-Mounts](../4-storage/TrueNAS/NFS-Client-Mounts.md)); moving them to `10.10.40.5` is issue #5. NIC in [`opentofu/vms/imported.tf`](../../opentofu/vms/imported.tf) (on VLAN 10 in Proxmox today, not 40: see [TrueNAS](../4-storage/TrueNAS/README.md)); setup in [Virtual Interfaces](../2-proxmox/pve/Virtual%20Interfaces.md). Intra-zone in the firewall — no new rule needed.

**NFS mounts before compose up:** Tube Archivist and Restic require their TrueNAS NFS mounts to exist before `docker compose up`. If the mount is missing, the container starts with an empty directory and data loss follows silently. Always verify: `mount | grep nfs`

**Immich version pinning:** `immich/home` and `immich/eros` must run the same `IMMICH_VERSION` in their `.env.sops` files. Mismatched versions corrupt the database.

**A broken bind mount can silently run for months with zero symptoms:** pocket-id's production
compose file had a stray trailing `"` baked into its volumes line
(`/app/data"` instead of `/app/data`) — Docker mounted the host path to a *literally-quoted*
destination inside the container, a path Pocket-ID's own process never wrote to. Its real
database lived entirely in the container's ephemeral writable layer since April 2026 (confirmed
by matching `docker inspect .Created` against the host directory's `stat` birth time), invisible
because `docker restart` preserves that layer — only a `docker compose down`/`rm` + `up` (i.e.
exactly what a routine redeploy does) would have destroyed it, with no warning. Caught while
migrating to SOPS (per-service `docker inspect .Mounts` review is now standard practice for that
process). **Lesson:** a working container is not proof a bind mount is working — verify the
*data* is actually landing on the host (`ls` the host path directly, don't just trust
`docker inspect`'s reported mount) before trusting any bind-mount-backed service, especially
ones you don't restart/redeploy often enough to notice data isn't surviving. See
`apps/docker/pocket-id/README.md` and commit `6b1daf6`.

**Every container caps its logs.** Docker keeps container logs forever unless told otherwise:
on 2026-10-20, 65 of 66 containers on dock-prod had no limit (Unbound 3.3 GB, Gatus 3.2 GB,
Loki, the CrowdSec bouncer and CrowdSec 1.3-1.4 GB each). Every service in `apps/docker` now sets
`max-size: "20m"` and `max-file: "3"` (60 MB per container at most) in its `json-file` logging block; Alloy reads those files and ships them to Loki (a block without `tag` keeps the logs local). A new service copies the block from any compose file. The `docker/daemon-config` playbook sets the same
as the daemon default, for anything started without a `logging:` block, and caps journald at 1 GB.
The cap applies when a container is **recreated** (next deploy), not on restart.
History: the Docker Loki plugin, used until 2026-11-27, never deleted a removed container's local copy: 1,982 orphaned copies, **136 GB**, had piled up on dock-prod since February 2025, and a daily cleanup timer (`docker/log-cleanup`, now in `_sunset`) dealt with it. The plugin and the timer are removed from both hosts.

**CrowdSec (retired 2026-10-21):** its bouncer used to sit in front of every Traefik route and fail
closed; it guarded only LAN/Tailscale traffic (all whitelisted, 0 decisions). Record:
[5-security/_sunset/CrowdSec.md](../5-security/_sunset/CrowdSec.md); code and a way back:
`apps/docker/_sunset/crowdsec/README.md`.

**Docker network address pool exhaustion:** dock-prod runs enough Compose projects (~30+, each usually creating its own bridge network) that Docker's *default* address pool eventually runs out, failing new `docker compose up`s with `all predefined address pools have been fully subnetted` — creates no containers, so it's safe/non-destructive, just blocks the deploy. Two-part fix:

1. **Prune true orphans first** — networks with zero attached containers, left behind by removed/renamed services:
   ```sh
   docker network ls --format '{{.Name}}' | while read net; do
     count=$(docker network inspect "$net" --format '{{len .Containers}}' 2>/dev/null)
     echo "$net: $count containers"
   done
   # then, for confirmed-0-container networks only (never blanket `docker network prune`
   # without checking first — some 0-container networks may be `external: true` ones a
   # compose file expects to already exist, not real orphans):
   docker network rm <name> <name> ...
   ```
2. **Widen the pool** (dock-prod is on `172.17.0.0/16`, 256 `/24` networks, in `/etc/docker/daemon.json`) so this stops recurring:
   ```sh
   sudo tee /etc/docker/daemon.json > /dev/null <<'JSONEOF'
   {
     "default-address-pools": [
       { "base": "172.17.0.0/16", "size": 24 }
     ]
   }
   JSONEOF
   sudo systemctl restart docker
   ```
   Only affects *new* networks going forward — existing networks keep their current subnet,
   nothing gets renumbered.

> [!CAUTION]
> **Picking a new base is not just "pick anything unused-looking."** The first widening attempt
> here used `172.20.0.0/17` — which looked reasonable (clear of the Torrent VLAN's
> `172.16.20.0/24`) but turned out to directly collide with a pre-existing legacy Docker network
> already sitting on `172.20.0.0/16`, and **broke Docker entirely** — `systemctl restart docker`
> failed because Docker's own default `bridge` network re-creation hit the same exhausted-pool
> error, taking down every container on the host for several minutes. Before picking a base,
> enumerate every subnet already in use (`ip -4 addr show | grep -A1 'br-'` — works even with
> `dockerd` down, since bridge interfaces persist at the kernel level independent of the daemon)
> and confirm zero overlap. Full incident writeup, including the recovery steps and why
> `172.17.0.0/16` was chosen instead:
> [Docker Network Pool Incident](Docker-Network-Pool-Incident.md).

**Quick container shell access without hunting for IDs:** add this to `~/.bashrc` on dock-prod
(fuzzy-matches container names, falls back cleanly if nothing matches):

```sh
dexec() {
  if [ -z "$1" ]; then
    echo "Usage: dexec <container-name-or-partial-match>"
    return 1
  fi
  local match
  match=$(docker ps --format '{{.Names}}' | grep -i "$1" | head -1)
  if [ -z "$match" ]; then
    echo "No running container matching '$1'"
    return 1
  fi
  echo "→ $match"
  docker exec -it "$match" sh
}
```
Usage: `dexec hoard` finds and shells into `hoarder` without needing the exact name or a
`docker ps | grep` round-trip first. A lighter alternative to Portainer's console-exec feature
for quick SSH-session use. Portainer still runs (`apps/docker/portainer/`), but it's slated for
retirement (manual changes = drift, Roadmap 1.7).

---

## Athena — Management Stack

Athena runs **Bind9, Gitea, and Semaphore** (no Traefik — that's on dock-prod), plus its monitoring agents (`apps/docker/alloy-athena`: Alloy ships the container logs to Loki on the monitor VM, cAdvisor exports container metrics). Start in order:

```sh
# 1. DNS — everything resolves through this
cd apps/docker/bind9 && docker compose up -d

# 2. Git server + runner
cd apps/docker/gitea && docker compose up -d

# 3. Ansible UI (from here, retire the laptop)
cd apps/docker/semaphore && docker compose up -d
# Set up in Semaphore UI: SSH key, Gitea repo, inventory path

# 4. Logs to Loki on the monitor VM (start it once the monitor VM is up)
cd apps/docker/alloy-athena && docker compose up -d
```

A plain `docker compose up -d` only works for a service without secrets. A service with a `.env.sops` (Gitea and Semaphore have one) is started on Athena, where the age key is, with `scripts/sops-run.sh <service> up -d`. Once Semaphore runs, use its `sops-deploy` template for everything else: it decrypts on Athena and copies the secrets to the host, which is the only way for dock-prod (no age key there) and for secrets that are files (`*.sops`, such as Traefik's Cloudflare token). The `docker compose up -d` lines in the dock-prod list below show the order, not the command.

---

## dock-prod — Production Services

Bind9 (DNS, on Athena) must be up first. Traefik comes up first here, since everything
user-facing is fronted by it. Then the monitoring agents: their stack creates the `metrics`
network that AdGuard, UniFi and Jellyfin join.

```sh
# 1. Reverse proxy + TLS. The Cloudflare token is in git, encrypted (cf_api_token.txt.sops):
#    Semaphore's sops-deploy (service=traefik, Limit dock-prod) decrypts it on Athena and puts
#    cf_api_token.txt next to the compose file before starting Traefik
cd apps/docker/traefik && docker compose up -d

# 1b. Monitoring agents: logs and container metrics to the monitor VM; creates the metrics network
cd apps/docker/alloy-dock-prod && docker compose up -d

# 2. DNS filtering (LAN ad-block for WiFi/guest)
cd apps/docker/adguard && docker compose up -d

# 3. Notifications (so subsequent playbooks can alert you)
cd apps/docker/ntfy && docker compose up -d

# 4. Password manager
cd apps/docker/vaultwarden && docker compose up -d

# 6. Identity / SSO
cd apps/docker/pocket-id && docker compose up -d

# 7. (n8n, the automation step, is retired)

# 8. Media (NFS mounts must be present first)
sudo mount -a && mount | grep nfs   # verify before starting
cd apps/docker/jellyfin && docker compose up -d
cd apps/docker/immich/home && docker compose up -d
cd apps/docker/immich/eros && docker compose up -d   # GPU transcoding instance

# 9. NFS-dependent services
cd apps/docker/tube-archivist && docker compose up -d
cd apps/docker/restic && docker compose up -d

# 10. Everything else
for svc in paperless-ngx mealie freshrss hoarder homepage \
           searxng home-assistant grimmory docs \
           glances portainer pinchflat \
           fasten-health ezbookkeeping unifi; do
  cd apps/docker/$svc && docker compose up -d && cd -
done
```

---

## monitor — Central Monitoring

The monitor VM (VM 112, `opentofu/vms`) runs one stack, [`apps/docker/monitoring`](../../apps/docker/monitoring/README.md): Prometheus, Alertmanager, Grafana, Loki, the blackbox uptime checks, the Proxmox exporter, and its own Alloy and cAdvisor. It moved off dock-prod on 2026-12-07 so that monitoring has its own memory and disk and doesn't go down with the host it watches.

```sh
# 1. The VM: base, data disk, repo checkout (from the Mac; see ansible/playbooks/ubuntu/setup-monitor)
# 2. The stack, with its secrets: Semaphore sops-deploy, service=monitoring, Limit monitor
cd apps/docker/monitoring && docker compose up -d
```

Its data (`/home/hughboi/data/{prometheus,alertmanager,grafana,loki}`) is on the VM's data disk, which PBS backs up with the VM (`daily-docker-hosts`). The other hosts reach it by address: the Alloys push to `10.10.10.12:3100` (Loki) and `10.10.10.12:9090` (Prometheus), and Traefik on dock-prod routes `grafana`, `alertmanager`, `loki` and `metrics.hughboi.cc` to it.

---

## Full Service List

Every live service, from [`apps/docker/deploy-targets.txt`](../../apps/docker/deploy-targets.txt)
(the file deploy-on-merge reads). Hostnames are the `Host()` rules in each service's Traefik labels
(Athena's services: the file routes in `apps/docker/traefik/data/config.yaml`). Retired apps (33,
each with its reason): [`apps/docker/_sunset/`](../../apps/docker/_sunset/README.md).

| Service | Host | URL | Purpose |
| --- | --- | --- | --- |
| Gitea | Athena | https://gitea.hughboi.cc | Self-hosted Git |
| Gitea runner (`hermes`) | runner (VM 111) | — | Runs every CI job: checks, deploy-on-merge, scheduled jobs ([README](../../apps/docker/gitea-runner/README.md)) |
| Semaphore | Athena | https://semaphore.hughboi.cc | Ansible Web UI (no schedules of its own: the timed jobs are started by the scheduled-jobs timers on Athena, `ansible/semaphore/scheduled-jobs.tsv`) |
| OpenTofu state (`tofu-state`) | Athena | — (loopback and the `tofu-state` Docker network only) | Postgres holding the state of the `opentofu/` folders, encrypted by OpenTofu ([README](../../apps/docker/tofu-state/README.md)) |
| Bind9 (+ Unbound, exporter) | Athena | 10.10.10.8:53 | Authoritative LAN DNS |
| Alloy + cAdvisor (`alloy-athena`) | Athena | — | Ships Athena's container logs to Loki and exports its container metrics to Prometheus, both on the monitor VM |
| Monitoring (`monitoring`) | monitor (VM 112) | https://grafana.hughboi.cc, https://alertmanager.hughboi.cc, http://10.10.10.12:9090 | The central monitoring stack: Prometheus, the **central Alertmanager**, Grafana, Loki, blackbox uptime checks, the Proxmox exporter. Talos sends its alerts and metrics here ([README](../../apps/docker/monitoring/README.md)) |
| Traefik | dock-prod | https://traefik.hughboi.cc | Reverse proxy + TLS for `*.hughboi.cc` (fronts all services, incl. Athena's and TrueNAS; the Proxmox hosts and PBS serve their own names and certificates: [Certificates](../5-security/Certificates.md)) |
| AdGuard (+ Unbound) | dock-prod | https://adguard.hughboi.cc | DNS resolver + ad blocker. Per `network/unifi/dhcp.tsv` it is the second DNS server of the Talos and Tailscale networks today; IoT, Home and Guest ask Quad9 |
| Vaultwarden | dock-prod | https://vaultwarden.hughboi.cc | Self-hosted Bitwarden |
| Pocket ID | dock-prod | https://pocket.hughboi.cc | OIDC provider (SSO) |
| ntfy | dock-prod | https://ntfy.hughboi.cc | Push notifications ([Notifications.md](../Notifications.md)) |
| alloy-dock-prod | dock-prod | https://alloy.hughboi.cc | dock-prod's monitoring agents: Alloy (logs to Loki, and the exporters on dock-prod's Docker networks to Prometheus, by push), cAdvisor, the Intel GPU exporter. The central monitoring itself is on the monitor VM ([below](#monitor--central-monitoring)) |
| Restic | dock-prod | — | Backups of dock-prod data to TrueNAS |
| Portainer | dock-prod | https://portainer.hughboi.cc | Container management UI (slated for retirement, Roadmap 1.7) |
| Glances | dock-prod | 10.10.10.10:61208 | Host metrics dashboard/API (slated for retirement, Roadmap 1.7) |
| Docs | dock-prod | https://docs.hughboi.cc | This documentation site |
| UniFi Controller (+ unpoller) | dock-prod | https://unifi.hughboi.cc | Network controller; unpoller exports UniFi metrics to Prometheus |
| Jellyfin | dock-prod | https://jellyfin.hughboi.cc | Media server |
| Immich (home) | dock-prod | https://immich.hughboi.cc | Photo management |
| Immich (eros) | dock-prod | https://eros.hughboi.cc | Second Immich instance (GPU transcoding) |
| Tube Archivist | dock-prod | https://yt.hughboi.cc | YouTube archiver |
| Pinchflat | dock-prod | https://pinchflat.hughboi.cc | YouTube downloader (yt-dlp) that writes plain files; replaces Tube Archivist for most content |
| Paperless-ngx | dock-prod | https://paperless.hughboi.cc | Document management |
| Mealie | dock-prod | https://mealie.hughboi.cc | Recipe manager |
| FreshRSS | dock-prod | https://freshrss.hughboi.cc | RSS reader |
| Hoarder | dock-prod | https://hoarder.hughboi.cc | Bookmark manager |
| Grimmory | dock-prod | https://grimmory.hughboi.cc | (see `apps/docker/grimmory/`) |
| Home Assistant | dock-prod | https://home-assistant.hughboi.cc | Home automation |
| Fasten Health | dock-prod | https://fastenhealth.hughboi.cc | Health records |
| EzBookkeeping | dock-prod | https://bookkeeping.hughboi.cc | Finance tracker |
| SearXNG | dock-prod | https://search.hughboi.cc | Private search engine |

Recently retired (2026-10): Wazuh, CrowdSec, Gatus, Mailrise, the Docker Alertmanager that
Mailrise fed, change-detection.

---

## Adding a New Docker Service

1. Create `apps/docker/<name>/compose.yaml` (copy a service's capped `logging:` block, see
   Important Rules) and `.env.example` with the variable names only
2. Secrets: `scripts/sops-migrate.sh <name>` creates `.env.sops` (see
   [8-gitops/sops-secrets.md](../8-gitops/sops-secrets.md)); never commit `.env`
3. Add a line for it to `apps/docker/deploy-targets.txt` (host + `sops` or `plain`), then commit,
   push, merge: the merge deploys it ([Deploy on merge](Deploy-On-Merge.md)). By hand: the Semaphore
   `sops-deploy` template (`service=<name>`, Limit = its host)
4. Add an uptime check for it: an entry in `apps/docker/monitoring/prometheus/uptime-targets.yaml`

---

## Docker maintenance

Semaphore has **no schedules** of its own. The scheduled ones below are started by the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`; Roadmap 1.2, done); the others run by hand. Everything on a timer is listed in [Schedules.md](../Schedules.md).

| Playbook | Schedule | Purpose |
| --- | --- | --- |
| `docker/image-prune` | Weekly (template `docker-image-prune`) | Remove unused images on dock-prod |
| `docker/postgres-maintenance` | Monthly (template `postgres-maintenance`) | VACUUM ANALYZE on all Postgres instances |
| `docker/compose-health` | By hand | Catch containers that crashed; the `ContainerRestarting` and `ContainerOutOfMemory` alerts cover it day to day |
| `ubuntu/ssl-cert-expiry` | By hand | Certificate expiry report; Prometheus watches every HTTPS endpoint instead ([Certificates](../5-security/Certificates.md)) |

Also automatic (systemd timers that playbooks install on the hosts, not Semaphore): the database dumps (`docker/db-dumps`, daily 23:30 on dock-prod), the Pocket ID snapshots (`docker/pocket-id-backup`, every 15 minutes), the Vaultwarden backup (`vaultwarden/backup.yaml`, daily 08:00) and `docker/repo-sync`, which keeps each host's checkout at `main`. `docker/log-cleanup` was retired with the Loki plugin (2026-11-27).
