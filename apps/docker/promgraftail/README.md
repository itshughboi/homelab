# Promgraftail — Observability Stack

The central metrics and logging stack for the homelab. All observability runs here.

See [loki/README.md](loki/README.md) for detailed Loki setup (log collection is via Alloy — see the Alloy section below).

## Services

| Container | Image | URL | Purpose |
|---|---|---|---|
| `grafana` | `grafana/grafana` | https://grafana.hughboi.cc | Dashboards and visualization |
| `loki` | `grafana/loki` | https://loki.hughboi.cc | Log aggregation and query |
| `prometheus` | `prom/prometheus` | `127.0.0.1:9070` on dock-prod only (not via Traefik, not reachable from the LAN; see *Reaching Prometheus* below) | Metrics scraping and alerting |
| `alloy` | `grafana/alloy` | `127.0.0.1:12345` UI / `alloy.hughboi.cc` | Log collection → Loki (replaced promtail) |
| `influxdb` | `influxdb` | https://influxdb.hughboi.cc | Time-series DB for Telegraf/SNMP metrics |
| `telegraf` | `telegraf` | — (no UI) | SNMP + host metrics collector → InfluxDB |
| `alertmanager` | `quay.io/prometheus/alertmanager` | https://alertmanager.hughboi.cc (LAN + Tailscale only) | Routes every alert in the lab: ntfy first, Discord second |
| `blackbox` | `quay.io/prometheus/blackbox-exporter` | — (no UI) | Probes for the uptime checks (`prometheus/uptime-targets.yaml`) |
| `pve-exporter` | `prompve/prometheus-pve-exporter` | — (no UI) | Proxmox VMs, hosts and storage (`pve-exporter/README.md`) |
| `intel-gpu-exporter` | built here (`./intel-gpu-exporter`) | — (no UI) | Intel GPU usage for Prometheus (job `intel_gpu`) |
| `cadvisor` | `cadvisor` | — (no UI) | Per-container CPU, memory, network and disk for Prometheus (job `cadvisor`, dashboard **Docker containers**). Runs next to Telegraf/InfluxDB until those are retired (#280) |

> [!NOTE] Migrated into the repo (Aug 2026)
> This stack was reconciled from its old drifted location `/home/hughboi/promgraftail`
> into this git-tracked dir, matching the homelab convention: **app code here, runtime
> data under `/home/hughboi/data/`**. Grafana + InfluxDB data were preserved (moved);
> Loki's ~19G of historical logs were intentionally wiped and started fresh (they
> regenerate). Images were re-pinned to current stable versions. Config files are now
> mounted with relative `./` paths from this dir.

> [!NOTE] Promtail → Alloy (done, 2026-08)
> Log collection runs on **Grafana Alloy** (`alloy` service, config at
> `alloy/config.alloy`). It replaced the EOL Promtail, which is archived at
> `apps/docker/_sunset/promtail/`. Alloy ships: dock-prod `/var/log/*`, every container's log (read from Docker's json-file logs), the UniFi gateway's syslog (`:1542→1515/udp`) and the AdGuard query log (JSON). The Docker `loki` logging driver is no longer used anywhere (finished 2026-11-27).

All services are on the `promgraftail` Docker network. Grafana, Loki, InfluxDB, Alloy, Alertmanager and Prometheus also join the `proxy` network for Traefik routing (Prometheus only for the Talos nodes' remote-write and query paths on `metrics.hughboi.cc`, and to scrape Traefik).

## Network Layout

```
Internet → Traefik → [grafana, loki, influxdb, alloy]
                            ↕
                    promgraftail network
                  [prometheus, alloy, telegraf]
                            ↕
              Other stacks (unifi, unbound-exporter → shared network)
```

Prometheus's UI is **not** exposed via Traefik (only `metrics.hughboi.cc/api/v1/write` and the query paths, for the Talos node addresses). Access it via SSH tunnel if needed.

## Config Files (all in this repo dir, mounted `./` relative)

| File | Service | Purpose |
|---|---|---|
| `prometheus/prometheus.yaml` | prometheus | Scrape configs and alerting rules pointer |
| `prometheus/rules/*.yaml` | prometheus | Alert rule definitions, one file per subject |
| `prometheus/uptime-targets.yaml` | prometheus | What the uptime checks probe |
| `blackbox/blackbox.yaml` | blackbox | Probe modules for the uptime checks |
| `alertmanager/alertmanager.yaml` | alertmanager | Alert routing and receivers |
| `loki/config.yaml` | loki | Loki storage and retention config |
| `alloy/config.alloy` | alloy | Log collection: varlogs, container logs, UniFi gateway syslog, AdGuard querylog → Loki |
| `telegraf/telegraf.conf` | telegraf | SNMP and host input configs |

All config files are mounted `:ro`. A config change reaches the containers by merging it: deploy on merge (Semaphore `sops-deploy`, service `promgraftail`, dock-prod) recreates the containers when a file in this folder changed. Secrets: `.env.sops`, `grafana/oidc.env.sops`, `alertmanager/*.sops` and `pve-exporter/pve.yaml.sops`, all decrypted by that deploy.

## Grafana

**Login:** "Sign in with Pocket ID" (members of the Pocket ID group `admin` become Grafana admins), like the Talos Grafana. The local `admin` user stays as break-glass. Settings: `GF_AUTH_GENERIC_OAUTH_*` in `compose.yaml`; client ID and secret in `grafana/oidc.env.sops` (created with `scripts/pocket-id-client.sh`, see its header).
**Runs as `user: "472:0"`** (Grafana's default UID, group root). It used to run as `0` (root inside the container) because of a write-permission issue on the data dir `/home/hughboi/data/grafana`; `compose.yaml` has since been switched back to 472.

### Data Sources (provisioned as code)

Data sources are **provisioned**, not added in the UI — files in
`grafana/provisioning/datasources/` (mounted read-only into the container):
- **Prometheus:** `http://prometheus:9090` (`prometheus-loki.yaml`; also as "Unifi Poller", the name the UniFi dashboards use)
- **Loki:** `http://loki:3100` (`prometheus-loki.yaml`; one Loki only, the old `loki-secure` through Traefik was removed 2026-11-24)
- **InfluxDB:** `http://influxdb:8086` — Flux, org `homelab`, bucket `telegraf`, token from
  `${INFLUX_TOKEN}` (env-substituted at load; keeps the datasource token in sync with the
  InfluxDB admin token). UID is pinned so dashboards referencing it keep resolving.

### Dashboards (provisioned as code)

Dashboards are provisioned from `grafana/dashboards/` (folder-per-subdirectory via
`foldersFromFilesStructure: true`). Do **not** import via the UI and leave it there — it
lives only in `grafana.db` and is lost on rebuild. Instead drop the JSON into the right
subfolder (strip `id`/`version`, keep a stable `uid`) and it's picked up within 30s.

Grafana-13 provisioning gotchas (learned in
[#51](https://gitea.hughboi.cc/hughboi/homelab/issues/51)):
- **A UID already owned by a UI-imported dashboard blocks provisioning** — the file won't
  take over that uid. To git-back an existing UI dashboard you must delete the UI copy from
  `grafana.db` first (stop grafana, `DELETE FROM dashboard WHERE uid=...`, restart) so the
  file provider can claim the uid.
- **Don't create a folder named `General`** under `grafana/dashboards/` — it collides with
  Grafana's built-in General folder and **aborts the entire provisioning walk** (every
  dashboard silently fails to load, not just that folder).
- Grafana 13 stores file-provisioned dashboards via the new provisioning backend, so they
  won't necessarily show up in the legacy `dashboard` SQLite table — verify in the UI, not
  by querying `grafana.db`.

## Prometheus

Config at `prometheus/prometheus.yaml`. Key scrape jobs:
- `node` — host metrics (node exporter on dock-prod, Athena and the Proxmox hosts); `talos-nodes` for the Talos machines
- `traefik` — dock-prod's Traefik request metrics at `traefik:8082` over the Docker `proxy` network (Prometheus joins it; the port isn't published). Own `sample_limit: 20000` (router/service × code × buckets). Dashboard: *Infrastructure → Traefik (dock-prod)* (`grafana/dashboards/Infrastructure/traefik.json`, grafana.com 17346)
- `unifipoller` — scrapes unifi-poller container on the `promgraftail` network (no host port needed — container-to-container)
- `cadvisor` — per-container CPU, memory, network and disk on dock-prod (the `cadvisor` container here) and on Athena (`apps/docker/alloy-athena`, `10.10.10.8:18080`), since 2026-11-27. Own `sample_limit: 20000`. Dashboard: *Docker → Docker containers*
- `pve` — Proxmox VMs, hosts and storage for pve-srv-1 and the mini-PC cluster, through the `pve-exporter` container (since 2026-11-27; `pve-exporter/README.md`). Dashboard: *Proxmox → Proxmox VMs*
- `alloy` — the log shippers' own metrics (dock-prod and Athena)

### Reaching Prometheus

Its port is bound to dock-prod's localhost (#50), so `10.10.10.10:9070` is refused from anywhere else. The Talos cluster has its own Prometheus, which does not hold these rules.

- **Rules and their state, no extra access:** Grafana → Alerting → Alert rules, the data-source-managed section.
- **From a terminal:** `ssh hughboi@10.10.10.10 "curl -s localhost:9070/api/v1/rules" | jq -r '.data.groups[].name'`
- **The UI:** `ssh -N -L 9070:127.0.0.1:9070 hughboi@10.10.10.10`, then `http://localhost:9070` on your machine for as long as that runs.

Alert rules, one file per subject in `prometheus/rules/`:

| File | Alerts on |
|---|---|
| `watchdog.yaml` | the heartbeat that proves alerting itself works |
| `hosts.yaml` | every machine's disk, memory, systemd units, clock, temperature |
| `uptime.yaml` | the HTTPS and DNS uptime checks |
| `backups.yaml` | failed, stale or missing backups |
| `cluster.yaml` | the Talos cluster as seen from outside |
| `logs.yaml` | a log shipper that is down or dropping logs |
| `containers.yaml` | on dock-prod and Athena: a container killed for memory, restarting in a loop, or above 90% of its memory limit; cAdvisor itself down |
| `proxmox.yaml` | a Proxmox host offline, a start-at-boot guest stopped, a storage above 85%; the exporter getting no answer |
| `drift.yaml` | live UniFi firewall, Tailscale policy or device tags no longer matching git; the hourly check on Athena failing or not running |

**This is the central monitoring stack** (2026-10-22): it sits outside the Talos cluster and watches
everything, including the cluster. Prometheus here scrapes the Docker hosts and the Talos nodes,
runs the uptime checks (`blackbox` + `prometheus/uptime-targets.yaml`), evaluates `prometheus/rules/`,
and receives the cluster's metrics by remote write (`metrics.hughboi.cc`, Talos node IPs only; 30 days,
40 GB cap). The **Alertmanager** here routes every alert in the lab (`alertmanager/alertmanager.yaml`,
UI `alertmanager.hughboi.cc`, LAN + Tailscale only; Discord/healthchecks URLs decrypted on deploy from
`alertmanager/*.sops`). Policy: `docs/Notifications.md`. Dashboards copied from the cluster (Uptime,
DNS, Storage) read the pushed data through the same `DS_PROM` variable as the rest.

## Alloy (log collector)

Grafana Alloy is this stack's log collector (replaced Promtail, which is now
sunset — see `apps/docker/_sunset/promtail/`). Config: `alloy/config.alloy`.
UI at `127.0.0.1:12345` (also `alloy.hughboi.cc`).

Ships to Loki:
- **dock-prod `/var/log/*log`** (`loki.source.file "varlogs"`, label `job=dock-prod_varlogs`)
- **Container logs** of every service on dock-prod (`loki.source.file "docker"`, labels `container_name`, `compose_project`, `compose_service`, `host`)
- **UniFi gateway syslog** received on `:1515/udp` (published `1542`), `job="unifi"`; two noisy line types are dropped
- BIND9's query log comes from Athena's own Alloy as container logs (`container_name="bind9"`); the old syslog receiver on `:1514` was unused and is removed
- **AdGuard query log** JSON (`loki.process "adguard"`) — client/blocked/qtype labels,
  raw JSON kept as the log body for `| json` in Grafana

Deliberately **not** collected by Alloy:
- **unbound logs** — unbound logs to a file inside its own container; re-adding this
  needs a shared path or stdout first (future work). unbound *metrics* are covered
  separately by `unbound-exporter` (see the adguard stack + `unbound` Prometheus job).

Optional host/docker **metrics** sections are present but commented out in
`config.alloy` — enabling them is a separate decision from the log collection.

## Telegraf

Runs as `telegraf:988` (the telegraf group on the host, needed for docker.sock access). Collects:
- Host system metrics (CPU, memory, disk, network) via host filesystem mounts
- SNMP metrics (configured in `telegraf.conf`) → pushed to InfluxDB

## InfluxDB

InfluxDB **2.x** (not 1.x). Two things about 2.x that have bitten us:

- **Data path is `/var/lib/influxdb2`** — NOT `/var/lib/influxdb` (that's the 1.x path).
  The compose bind is `/home/hughboi/data/influxdb2:/var/lib/influxdb2`. Getting this
  wrong is exactly what caused [#61](https://gitea.hughboi.cc/hughboi/homelab/issues/61):
  the old bind pointed at the 1.x path, so 2.x silently ran on a fresh anonymous volume
  and telegraf got 401s writing to a repo with no matching org/token.
- **Setup is automated via env, not the web UI.** `DOCKER_INFLUXDB_INIT_MODE=setup` plus
  `DOCKER_INFLUXDB_INIT_{USERNAME,PASSWORD,ORG,BUCKET,ADMIN_TOKEN}` (all from `.env.sops`
  as `INFLUX_*`) create the org (`homelab`), bucket (`telegraf`), and admin token on first
  run. Do NOT set these up by hand in the UI — that path is only used if the init env is
  missing. The same `INFLUX_TOKEN` is injected into telegraf, grafana (for the provisioned
  datasource), and any other writer.

- Web UI on https://influxdb.hughboi.cc, also `127.0.0.1:8086` from the host (bound to
  localhost only per the #50 port hardening; the old `8089/udp` line-protocol listener was
  removed in the same pass).

> **After any fresh InfluxDB init, external writers must be re-pointed.** Proxmox pushes
> metrics via its own Datacenter → Metric Servers config (on the PVE host, not this repo).
> When InfluxDB was rebuilt in #61 with a new org/bucket/token, Proxmox kept writing to the
> old target and its Grafana dashboards went empty — tracked in
> [#65](https://gitea.hughboi.cc/hughboi/homelab/issues/65). If you ever re-init InfluxDB,
> re-point every external writer (Proxmox, SNMP sources, etc.), not just the in-repo ones.

## Log Retention (Loki)

Loki keeps logs **45 days**, then the compactor deletes them — configured in
`loki/config.yaml` (`compactor.retention_enabled: true` +
`limits_config.retention_period: 1080h`). Without this, Loki keeps logs forever
and `/home/hughboi/data/loki` grows unbounded (it hit ~19G once and was wiped).

- To change the window: edit `retention_period` (e.g. `720h` = 30d, `2160h` = 90d)
  and restart loki. `1080h` = 45 days.
- The compactor runs every 10m; deletes have a 2h grace delay
  (`retention_delete_delay`).
- Rough growth: ~1–2 GB/day steady-state, so 45d ≈ 50–100 GB. Watch
  `du -sh /home/hughboi/data/loki` if disk gets tight and shorten the window.

## Upgrade Notes

- Grafana: back up `/home/hughboi/data/grafana` before upgrading — contains dashboards, data source configs, users.
- Loki: back up `/home/hughboi/data/loki` — contains the log chunks and index (bounded by the 45-day retention above).
- InfluxDB: back up `/home/hughboi/data/influxdb2` (2.x path — note the `2` suffix).
- Alloy, Telegraf: stateless config — no data to back up separately (Alloy keeps only file-tail positions in the `alloy_data` volume). Alertmanager keeps silences and its notification log in the `alertmanager_data` volume.
- Prometheus: `compose.yaml` gives it no bind mount or named volume for its data (30 days, 40 GB cap), so the metrics live in the volume the image declares and are not in any backup.

## Troubleshooting

**✅ Migration completed (Aug 2026):** the path/drift/version issues previously flagged here are
resolved. This stack now deploys from `/home/hughboi/homelab/apps/docker/promgraftail/` with
relative `./` config mounts, data under `/home/hughboi/data/`, live configs reconciled into the
repo (including the `bind9` syslog job), and images re-pinned to current stable versions. Two
version bumps required config fixes at the time: promtail's `bind9` syslog `labels:` had to move
*inside* the `syslog:` block, and telegraf's `inputs.docker` dropped the deprecated
`perdevice`/`total` fields (now `perdevice_include`/`total_include`).

**Still open (tracked as Gitea issues / future phases):**
1. ~~**Port hardening**~~ — DONE (#50): `3100`, `8086`, `9070` and Alloy's `12345` are bound to `127.0.0.1` in `compose.yaml`; Alertmanager's `9093` is not published (only its cluster port `9094` on `10.10.10.10`).
2. ~~**Promtail → Alloy**~~ — DONE (2026-08). Alloy is the log collector; Promtail archived in
   `apps/docker/_sunset/promtail/`. Prometheus has `--web.enable-remote-write-receiver` enabled so
   Alloy *could* also push host/docker metrics (sections are commented out in `config.alloy`).
3. ~~**Not yet SOPS-migrated**~~ — DONE: `.env.sops` and the other `*.sops` files are in this folder, and the stack deploys through `sops-deploy`.
4. ~~**Long-term uptime history**~~ — DONE: the `blackbox` exporter here is scraped by Prometheus (job `uptime`, `prometheus/uptime-targets.yaml`, dashboard *Infrastructure → Uptime*). Uptime Kuma and Gatus are retired.

**Grafana can't connect to Prometheus:**
- Both must be on the `promgraftail` network. Verify: `docker network inspect promgraftail | grep -A2 prometheus`
- Test from Grafana container: `docker exec grafana wget -qO- http://prometheus:9090/-/ready`

**Logs not appearing in Loki:**
- Check Alloy is running and its components are healthy: `docker logs alloy`, or the UI at
  `http://localhost:12345` (component graph shows per-source health).
- Container logs come through Alloy too: it reads Docker's json-file logs and drops lines without a `tag`. If one container's logs are
  missing, check that its `logging:` block has the standard `json-file` options with `tag` and `labels`.
- Check the Loki push endpoint: `curl http://localhost:3100/ready` (from host via port binding)

**Prometheus targets showing as down:**
- Navigate to `http://localhost:9070/targets` via SSH tunnel to see target status and error messages

**Alertmanager not sending alerts:**
- Check routing config in `alertmanager/alertmanager.yaml`
- Test with `amtool` from inside the container: `docker exec alertmanager amtool check-config /etc/alertmanager/alertmanager.yaml`
