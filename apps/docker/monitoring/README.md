---
tags: [area/monitoring, type/readme]
reviewed: 2026-12-18
---

# Monitoring: the central stack

The central metrics, logs and alerting for the whole lab, on the **monitor VM** (`10.10.10.12`, VM 112, `opentofu/vms`). It sits outside the Talos cluster and off the Docker hosts it watches, so a dead cluster or a dead dock-prod can't hide itself. Until 2026-12-07 it was the `promgraftail` stack on dock-prod; InfluxDB and Telegraf were retired in the same move ([`_sunset/telegraf-influxdb`](../_sunset/telegraf-influxdb/README.md)).

## Services

| Container | Image | Reached at | Purpose |
|---|---|---|---|
| `prometheus` | `prom/prometheus` | `http://10.10.10.12:9090` (LAN); `metrics.hughboi.cc` write and query paths for the Talos nodes only | Scrapes, evaluates the alert rules, receives remote write (Talos cluster, dock-prod's Alloy). 30 days, 40 GB cap |
| `alertmanager` | `quay.io/prometheus/alertmanager` | https://alertmanager.hughboi.cc (LAN + Tailscale, Pocket ID login; the Talos nodes reach `/api/v2/alerts` without one) | Routes every alert in the lab: ntfy first, Discord second, Watchdog to healthchecks.io. HA pair with the Talos Alertmanager (gossip on `10.10.10.12:9094`) |
| `grafana` | `grafana/grafana` | https://grafana.hughboi.cc | Dashboards. Pocket ID login |
| `loki` | `grafana/loki` | through `loki-gate`; `loki.hughboi.cc` for the Talos nodes only | Logs of every Docker host, 45 days |
| `loki-gate` | `traefik` | `https://10.10.10.12:3101` (mutual TLS, lab CA); `http://10.10.10.12:3100` while senders move | Loki's front door: every sender shows its own lab CA certificate |
| `blackbox` | `quay.io/prometheus/blackbox-exporter` | — | The uptime checks (`prometheus/uptime-targets.yaml`) |
| `pve-exporter` | `prompve/prometheus-pve-exporter` | — | Proxmox VMs, hosts and storage ([`pve-exporter/README.md`](pve-exporter/README.md)) |
| `alloy` | `grafana/alloy` | — | This VM's own `/var/log` and container logs to the Loki next to it |
| `cadvisor` | `ghcr.io/google/cadvisor` | — | This VM's per-container numbers (job `cadvisor`, `host="monitor"`) |

The `*.hughboi.cc` names are routes in the edge VM's Traefik ([`edge/dynamic/routes.yaml`](../edge/dynamic/routes.yaml)), with the allow lists `lan-and-tailscale`, `loki-senders-only` and `talos-nodes-only` defined there. dock-prod's Traefik still has the old routes, but DNS sends the names to the edge. Grafana and Alertmanager publish their ports on `10.10.10.12` for Traefik only.

## Loki's front door

Everything outside this stack reaches Loki through `loki-gate`: port 3101 asks every sender for a certificate from the lab CA (docs/5-security/Lab-CA.md; each host gets its own from `ansible/playbooks/ubuntu/lab-tls`). The old plain port 3100 stays open while the senders move, then `LOKI_PLAIN=off` in `compose.yaml` closes it. This stack's own Grafana, Alloy and Prometheus still use `loki:3100` on the stack's network.

### Who still uses the plain port

On the monitor VM; empty for a day means `LOKI_PLAIN=off` can go in:

```sh
docker logs --since 12h loki-gate 2>&1 | jq -r 'select(.entryPointName == "loki") | .ClientHost' | sort | uniq -c
```

## How data gets in

```text
dock-prod   Alloy (apps/docker/alloy-dock-prod) ── logs ───────────────► Loki        10.10.10.12:3100
            scrapes Traefik, unifi-poller,
            GPU, Jellyfin, cAdvisor, itself ────── remote write ───────► Prometheus  10.10.10.12:9090
Athena      Alloy (apps/docker/alloy-athena) ───── logs ───────────────► Loki
            cAdvisor 10.10.10.8:18080, Alloy :12345 ◄── scraped ──────── Prometheus
Talos       Prometheus ── remote write via Traefik (metrics.hughboi.cc) ► Prometheus
            Grafana ───── reads via Traefik (loki.hughboi.cc) ─────────► Loki
hosts       node exporters, Proxmox API, blackbox probes ◄── scraped ─── Prometheus
```

dock-prod pushes instead of being scraped, so nothing on dock-prod publishes a port for monitoring. The jobs it pushes keep the names they had (`traefik`, `unifipoller`, `intel_gpu`, `jellyfin`, `cadvisor` and `alloy` with `host="dock-prod"`), so dashboards and rules did not change. They are defined in [`../alloy-dock-prod/config.alloy`](../alloy-dock-prod/config.alloy), not in `prometheus/prometheus.yaml`. If that Alloy stops, `LogShipperSilent` fires (its series stop arriving rather than turning 0). It waits until Prometheus has run for 15 minutes: Prometheus refuses pushes while it starts up, so every redeploy of this stack leaves a short hole that is not Alloy's fault. Prometheus scrapes itself (job `prometheus`) for that start time.

## Config files

| File | Service | Purpose |
|---|---|---|
| `prometheus/prometheus.yaml` | prometheus | What is scraped here, and where alerts go |
| `prometheus/rules/*.yaml` | prometheus | Alert rules, one file per subject (table below). CI runs `promtool check rules` on them |
| `prometheus/uptime-targets.yaml` | prometheus | What the uptime checks probe |
| `blackbox/blackbox.yaml` | blackbox | Probe modules |
| `alertmanager/alertmanager.yaml` | alertmanager | Routing and receivers. The Talos Alertmanager uses the same file |
| `loki/config.yaml` | loki | Storage and retention ([`loki/README.md`](loki/README.md)) |
| `alloy/config.alloy` | alloy | This VM's logs |
| `grafana/provisioning/`, `grafana/dashboards/` | grafana | Data sources and dashboards, as code |

Config is mounted read-only. A merge deploys it: Semaphore `sops-deploy`, service `monitoring`, Limit `monitor` (`apps/docker/deploy-targets.txt`), which recreates the containers when a file here changed. Secrets, decrypted by that deploy: `grafana/oidc.env.sops`, `alertmanager/discord-webhook-url.sops`, `alertmanager/healthchecks-url.sops`, `pve-exporter/pve.yaml.sops`. There is no `.env.sops`.

## Data

On the VM's data disk (`/home/hughboi/data`, `ansible/inventories/host_vars/monitor.yaml`), backed up with the VM by PBS (`daily-docker-hosts`):

| Folder | Owner (uid:gid) | What |
|---|---|---|
| `prometheus/` | `65534:65534` (nobody) | The TSDB: 30 days, at most 40 GB |
| `alertmanager/` | `65534:65534` | Silences and the notification log |
| `grafana/` | `472:0` | `grafana.db`: users, preferences, anything not provisioned |
| `loki/` | `1000:1000` | Chunks and index, 45 days |

The owners matter: Docker creates a missing bind-mount folder as root, and then Prometheus, Alertmanager or Grafana can't write. On a rebuilt VM, restore the folders from PBS, or create them with these owners before the first deploy.

The data disk started at 60 GB (Prometheus used about 25 GB for 30 days on dock-prod). If it fills, grow it in `opentofu/vms/variables.tf` (README there, "Growing a data disk") rather than shortening retention.

## Grafana

- **Login:** "Sign in with Pocket ID" (Pocket ID group `admin` → Grafana admin), like the Talos Grafana. The local `admin` user is break-glass. Settings: `GF_AUTH_GENERIC_OAUTH_*` in `compose.yaml`; client ID and secret in `grafana/oidc.env.sops` (`scripts/pocket-id-client.sh`).
- **Runs as `472:0`**, Grafana's own user.
- **Data sources** are provisioned from `grafana/provisioning/datasources/prometheus-loki.yaml`: `prometheus` and `Unifi Poller` (both `http://prometheus:9090`; the UniFi dashboards use the second UID) and `loki` (`http://loki:3100`). The old `loki-secure` and `influxdb` data sources are deleted by the same file.
- **Dashboards** are provisioned from `grafana/dashboards/` (one folder per subfolder). Don't import in the UI and leave it there: it lives only in `grafana.db`. Put the JSON in the right subfolder (strip `id`/`version`, keep a stable `uid`); it is picked up within 30 s.
- Provisioning gotchas (Grafana 13, [#51](https://gitea.hughboi.cc/hughboi/homelab/issues/51)): a UID already owned by a UI-imported dashboard blocks the file from taking it (delete the UI copy from `grafana.db` first); a folder named `General` under `grafana/dashboards/` aborts the whole provisioning walk; file-provisioned dashboards don't necessarily show up in the legacy `dashboard` table, so check in the UI.
- The Talos Grafana loads some of these same files (`apps/kubernetes/talos/platform/kustomization.yaml`), and its Alertmanager uses `alertmanager/alertmanager.yaml`: CI counts changes there as Kubernetes changes too.

## Prometheus

Scraped here (`prometheus/prometheus.yaml`): `node` (every host's node exporter, including this VM), `talos-nodes`, `immich_api`, `uptime` (blackbox), `pve`, `loki`, `alertmanager`, `blackbox`, and `cadvisor` / `alloy` for this VM and Athena.

### Reaching Prometheus

Through `loki-gate`, like Loki: `https://10.10.10.12:9091` (Prometheus: UI, API, remote write) and `https://10.10.10.12:9095` (Alertmanager's API) ask every client for a lab CA certificate (docs/5-security/Lab-CA.md). dock-prod's Alloy and the log-shipper hosts write there with their own; the edge Traefik uses its own for `metrics.hughboi.cc` and `alertmanager.hughboi.cc`. Plain `http://10.10.10.12:9090` and `:9093` still answer through the gate while clients move; `METRICS_PLAIN=off` in `compose.yaml` closes them. To look at Prometheus yourself, use Grafana (Explore), which reaches it inside the stack. Who still uses the plain ports (on the monitor VM; empty for a day means ready to close):

```sh
docker logs --since 12h loki-gate 2>&1 | jq -r 'select(.entryPointName == "prom" or .entryPointName == "am") | "\(.entryPointName) \(.ClientHost)"' | sort | uniq -c
```

Alert rules, one file per subject in `prometheus/rules/`:

| File | Alerts on |
|---|---|
| `watchdog.yaml` | the heartbeat that proves alerting itself works |
| `meta.yaml` | the rest of the alerting pipeline: rules that fail, alerts that can't reach an Alertmanager, notifications that fail, Alertmanager, Loki or blackbox down |
| `storage.yaml` | what the backups land on: TrueNAS pool state and free space, Synology RAID and disk temperature, PBS datastore fullness and unverified backups, SMART on the physical disks, and a guard for when those metrics stop arriving |
| `hosts.yaml` | every machine's disk, memory, systemd units, clock, temperature; an NFS share that is not mounted or not answering (`NfsMountMissing`, from `nfs-mount-check` on the host) |
| `uptime.yaml` | the HTTPS and DNS uptime checks |
| `backups.yaml` | failed, stale or missing backups |
| `cluster.yaml` | the Talos cluster as seen from outside |
| `logs.yaml` | a log shipper that is down, silent or dropping logs |
| `containers.yaml` | on dock-prod, Athena and this VM: a container killed for memory, restarting in a loop, or above 90% of its memory limit; cAdvisor itself down |
| `proxmox.yaml` | a Proxmox host offline, a start-at-boot guest stopped, a storage above 85%; the exporter getting no answer |
| `drift.yaml` | live UniFi firewall, Tailscale policy or device tags no longer matching git; the hourly check on Athena failing or not running |

Policy for where alerts go: [docs/Notifications.md](../../../docs/Notifications.md).

## Alertmanager

Every alert in the lab ends up here and in its HA peer in the Talos cluster (`10.10.30.74`). The two gossip on 9094 (TCP and UDP; UniFi allows Talos → `10.10.10.12:9094`) and must share `--cluster.label=monitoring/kube-prometheus-stack-alertmanager`. Check the pair: UI → Status → Cluster shows 2 peers. ntfy runs on this VM too (`apps/docker/ntfy`): with this VM down, the Talos Alertmanager still reaches Discord, and healthchecks.io notices the missing Watchdog.

## Who can reach the ports

Grafana, Loki, Prometheus and Alertmanager have no login of their own (Grafana's is Pocket ID through Traefik). What protects them is a firewall on this VM, in front of the ports the stack publishes (since 2026-12-08, Audit-2026-12 S-40):

| Port | Who | Why |
|---|---|---|
| 3000 Grafana | edge, dock-prod | Traefik (grafana.hughboi.cc) |
| 3100 Loki, 3101 over mutual TLS | Athena, dock-prod, runner, unifi, edge, auth | The Alloys; Traefik (loki.hughboi.cc, the Talos nodes); the Vaultwarden vacuum playbook |
| 9090 Prometheus, 9091 over mutual TLS | dock-prod, runner, unifi, edge, auth; Tailscale on 9090 | The Alloys (remote write), Traefik (metrics.hughboi.cc), Homepage; you |
| 9093 Alertmanager, 9095 over mutual TLS | edge, dock-prod; Tailscale on 9093 | Traefik (alertmanager.hughboi.cc); you |
| 2586 ntfy | edge | Traefik (ntfy.hughboi.cc) |
| 9094 gossip, TCP and UDP | the six Talos nodes | The Talos Alertmanager |

The list is `published_ports_allow` in [`ansible/inventories/host_vars/monitor.yaml`](../../../ansible/inventories/host_vars/monitor.yaml), applied by [`playbooks/docker/published-ports-firewall`](../../../ansible/playbooks/docker/published-ports-firewall/main.yaml) (also part of `ubuntu/setup-monitor`). A new client is a line there and a run of that playbook. Anything dropped is logged: `sudo journalctl -k --grep published-ports-drop` on this VM shows who tried.

## Known gaps

- On the plain ports there is still no login: anything running on an allowed host can read every log and silence alerts. The mutual-TLS ports (3101, 9091, 9095) close that once every sender has moved and the plain ones go (`LOKI_PLAIN=off`, `METRICS_PLAIN=off` in `compose.yaml`).
- Your Mac arrives through the Tailscale gateway with its address replaced by the gateway's (`10.10.80.10`), so every tailnet device the Tailscale policy lets into Management passes too.
- The Talos cluster reaches Prometheus and Loki through the edge Traefik, so with the edge down the cluster's metrics stop arriving (its own Prometheus keeps two days).

## Troubleshooting

- **A target is down:** `http://10.10.10.12:9090/targets`. For the dock-prod jobs, look at Alloy on dock-prod instead: `docker logs alloy`, or its UI at https://alloy.hughboi.cc.
- **Logs missing:** check that host's Alloy (`docker logs alloy`; the alert `LogsDropped` says which). A container's logs only ship if its `logging:` block has the standard `json-file` options with `tag` and `labels`.
- **Grafana can't reach Prometheus:** `docker exec grafana wget -qO- http://prometheus:9090/-/ready`.
- **Alertmanager config:** `docker exec alertmanager amtool check-config /etc/alertmanager/alertmanager.yaml`.
- **Permission denied at start:** the data folder's owner (table under Data).

## Upgrades

Back up first by taking a PBS snapshot of VM 112 (all four data folders are on its disk). Keep promtool in CI (`.gitea/workflows/ci.yaml`, `PROMETHEUS_VERSION`) at the same version as the Prometheus image, and the Alloy and cAdvisor versions in step with `alloy-dock-prod` and `alloy-athena`.
