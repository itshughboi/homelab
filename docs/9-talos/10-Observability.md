# 10. Observability: metrics, logs, alerts, uptime

Goal: one place (Grafana) to see everything, and a notification on your phone **and** in Discord
when something breaks, plus a warning if the alerting itself dies.

```text
            in the cluster (namespace monitoring)                      on the monitor VM (apps/docker/monitoring)
node-exporter, kubelet, kube-state-metrics,      ┌──────────────┐  remote write  ┌────────────────────┐
Longhorn, cert-manager, Traefik, bind9 (Athena) ─►│  Prometheus  │ ─────────────► │ central Prometheus │
                                                  │  (15 days)   │  its alerts    ├────────────────────┤ ─► ntfy "talos-alerts"
                                                  └──────┬───────┘ ─────────────► │ central            │ ─► Discord (warning+)
pod logs + Kubernetes events ─► Alloy ─► Loki (7 days) ──┴─► Grafana (in-cluster)  │ Alertmanager       │ ─► healthchecks.io (Watchdog)
                                                                                   └────────────────────┘
```

**Alerts are routed by a pair of Alertmanagers** (since 2026-11-07): the central one on the monitor VM (on dock-prod until 2026-12-07) and this cluster's own (`alertmanager.enabled: true` in `platform/monitoring/values.yaml`). Both Prometheuses send every alert to both; the two gossip on port 9094 (Service `alertmanager-peer`, `10.10.30.74`) and share silences and the notification log, so one notification goes out while both are up, and one still goes out when either side is down. Both read the same routing file, `apps/docker/monitoring/alertmanager/alertmanager.yaml`. With dock-prod down, ntfy (which runs there) can't be reached; Discord and healthchecks.io still can. The whole picture: [docs/Notifications.md](../Notifications.md).

Gatus is retired (`_sunset/` here, and `apps/docker/_sunset/gatus` on Docker since 2026-10-21,
once the healthchecks.io dead man's switch was live): the uptime checks replace it.

## 10.0 Where monitoring lives (since 2026-10-22)

**Outside the cluster.** The central stack runs on the monitor VM, 10.10.10.12 (`apps/docker/monitoring`; on dock-prod until 2026-12-07): Prometheus,
Alertmanager, Grafana (`grafana.hughboi.cc`), Loki, the uptime checks (blackbox). This cluster keeps
its own kube-prometheus-stack, because pod, kubelet and API-server metrics can only be scraped from
inside, but it **pushes everything** to the central Prometheus (remote write to
`https://metrics.hughboi.cc/api/v1/write`, allowed only from the Talos nodes, label `cluster="talos"`)
and **sends its alerts** to the central Alertmanager as well as its own (the pair above).

So when the cluster is down you still see what happened up to that moment in `grafana.hughboi.cc`, and
you're told: the central stack scrapes the Talos nodes' node exporters directly (`HostDown`), checks
the API server and the apps from outside (uptime checks), and alerts when the cluster stops pushing
(`TalosMetricsMissing`). The Talos Grafana (`grafana.talos.hughboi.cc`) stays for in-cluster detail.

## 10.1 kube-prometheus-stack

Prometheus, Alertmanager, Grafana, node-exporter, kube-state-metrics and the Prometheus Operator in
one chart.

```bash
kubectl create namespace monitoring
kubectl label namespace monitoring pod-security.kubernetes.io/enforce=privileged   # node-exporter
helm repo add prometheus-community https://prometheus-community.github.io/helm-charts && helm repo update
helm install kube-prometheus-stack prometheus-community/kube-prometheus-stack -n monitoring \
  --version 92.10.1 -f apps/kubernetes/talos/platform/monitoring/values.yaml --wait --timeout 15m
```

Needs the `grafana-admin` Secret (chapter 8) to exist first, and for the in-cluster Alertmanager the `alertmanager-receivers` Secret and the `alertmanager-config` Secret (built by `platform/kustomization.yaml` from the central `alertmanager.yaml`).

`platform/monitoring/values.yaml`, the parts that matter:

| Setting | Why |
|---|---|
| `*SelectorNilUsesHelmValues: false` (serviceMonitor, podMonitor, rule, probe, scrapeConfig) | Pick up monitors/rules from **every** namespace, not only ones labelled with this release |
| `retention: 15d`, `retentionSize: 17GB`, 20 Gi Longhorn volume | 7-day uptime numbers; ~0.9 GB/day at ~250k series |
| `kubeEtcd`, `kubeControllerManager`, `kubeScheduler`: `endpoints` = the three control-plane IPs | Talos exposes them on the node IPs (`talos/lab/patches/controlplane.yaml`): etcd `:2381` HTTP, controller-manager `:10257` and scheduler `:10259` HTTPS with a token. Their alert rules are on; `kubeProxy` is off (Cilium replaces it) |
| `grafana.admin.existingSecret: grafana-admin` | Admin login from the encrypted Secret |
| `grafana.ini analytics.*: false` | No telemetry |
| `grafana.additionalDataSources: Loki` | Logs next to metrics |
| `additionalScrapeConfigs: bind9 → 10.10.10.8:9119` | BIND9 metrics from the `bind-exporter` container on Athena |
| `prometheusSpec.additionalAlertManagerConfigs` → `alertmanager.hughboi.cc` (HTTPS) | Sends this cluster's alerts to the central Alertmanager (monitor VM, through Traefik) |
| `alertmanager.enabled: true`, `configSecret: alertmanager-config`, `clusterAdvertiseAddress: 10.10.30.74:9094`, `additionalPeers: [10.10.10.12:9094]` | HA pair with the central Alertmanager (monitor VM; dock-prod until 2026-12-07) since 2026-11-07 (it was off from 2026-10-22 until then). Same config file as the central one; credentials from `alertmanagerSpec.secrets: [alertmanager-receivers]` |

## 10.2 Alerting

> [!IMPORTANT] The routing is one file, `apps/docker/monitoring/alertmanager/alertmanager.yaml`, used by both Alertmanagers: the **central** one on the monitor VM (since 2026-10-22; on dock-prod until 2026-12-07) and the in-cluster one (its HA peer since 2026-11-07). The `amtool` commands below work against either: as written here, or with `docker exec alertmanager amtool --alertmanager.url=http://localhost:9093 …` on the monitor VM. Silences are shared between the two. The central receiver
> secrets are SOPS files next to its config (`discord-webhook-url.sops`, `healthchecks-url.sops`).

### Routing

The whole picture (Proxmox, CI, Ansible, the dead man's switch, why ntfy sometimes shows no text):
[docs/Notifications.md](../Notifications.md). Changed 2026-10-22: Discord used to get *everything*.

| Alerts | Receiver | Timing |
|---|---|---|
| Everything (default) | `ntfy`: ntfy topic `talos-alerts` | group by `alertname`+`cluster`+`namespace`+`instance`; wait 30s, regroup 5m, repeat every 12h; resolved messages too |
| `severity` warning or critical | `ntfy-and-discord`: ntfy (priority high) **and** Discord, the channel that works off the network or when ntfy is down | same |
| `Watchdog` from the central Prometheus (always firing) | `deadmanswitch`: healthchecks.io ping | every ~50s |
| `Watchdog` from this cluster (`cluster="talos"`), `InfoInhibitor` | `null` (dropped) | |
| `category="backup"` | one `backup-…` receiver per backup job ([Notifications.md](../Notifications.md)) | repeat every 6h |

**Inhibition** (the chart's standard set, restated because overriding the config replaces it): a
critical alert hides warning/info alerts with the same name and namespace; a warning hides info;
and `InfoInhibitor` mutes `info` alerts (e.g. `CPUThrottlingHigh`) unless a real warning/critical
fires in the same namespace. Info alerts are context, not pages.

### Receivers (one-time setup)

| Receiver | Create it | Store it |
|---|---|---|
| Discord | Server settings → Integrations → Webhooks → New Webhook → copy URL | key `discord-webhook-url` |
| ntfy | Nothing: topic `talos-alerts` on `ntfy.hughboi.cc` accepts anonymous publish (internal only). Subscribe to it in the ntfy app | – |
| healthchecks.io | New check, **period 1 minute, grace 5 minutes**, notify by email/phone → copy the ping URL | key `healthchecks-url` |

```bash
apps/kubernetes/talos/secret.sh put platform monitoring alertmanager-receivers discord-webhook-url healthchecks-url
```

The **dead man's switch**: `Watchdog` is an alert that always fires. Alertmanager forwards it to
healthchecks.io every ~50 seconds. If Prometheus, Alertmanager, the cluster or its DNS dies, the
pings stop and **healthchecks.io** alerts you, from outside your network.

ntfy messages are rendered by ntfy itself (`tpl=yes`): title `[firing] AlertName`, body = each
alert's `summary`.

*Verify* (sends one test notification, then its resolution):

```bash
kubectl -n monitoring exec alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager -- \
  amtool --alertmanager.url=http://localhost:9093 alert add TalosAlertTest severity=warning namespace=test \
  --annotation='summary="Test alert - safe to ignore"'
```

### Silences

For known problems (waiting on a token, planned maintenance): Alertmanager UI → *New Silence*, or

```bash
kubectl -n monitoring exec alertmanager-kube-prometheus-stack-alertmanager-0 -c alertmanager -- \
  amtool --alertmanager.url=http://localhost:9093 silence add 'alertname="TargetDown"' 'job="prometheus-pve-exporter"' \
  --duration=24h --comment="waiting on Proxmox token"
```

Always set an expiry: a silence nobody remembers hides the next real problem.

### What alerts exist

| Source | Alerts |
|---|---|
| Chart (kubernetes-mixin, node-mixin) | `KubePodCrashLooping`, `KubePodNotReady`, `KubeDeploymentReplicasMismatch`, `KubePersistentVolumeFillingUp`, `NodeFilesystemAlmostOutOfSpace`, `NodeMemoryHighUtilization`, `TargetDown`, `Watchdog`, … |
| Chart, control plane | etcd (`etcdMembersDown`, `etcdNoLeader`, `etcdHighFsyncDurations`, `etcdDatabaseHighFragmentationRatio`, …), scheduler and controller-manager down/latency |
| `platform/monitoring/homelab-rules.yaml` | `NodeDown` (2 min), `NodeDiskUsageHigh` (85%), cert-manager (`CertificateNotReady`, `CertificateExpiringSoon` <14d, `CertificateExpiryCritical` <3d), Longhorn (`LonghornVolumeDegraded`, `…Faulted`, `LonghornNodeStorageFull`), `KubernetesPVCPending`, `KubeJobFailed` (replaces the chart's, which is switched off: only Jobs created in the last 24 h), Argo CD (`ArgoCdAppOutOfSync` 30 min for auto-sync apps, `ArgoCdAppUnhealthy` 15 min, `ArgoCdSyncFailed`; metrics from `controller.metrics` in the Argo CD values). `BackupJobMissing` (etcd or Longhorn backup without a success for 26 h), `BackupJobNeverSucceeded` |
| `apps/docker/monitoring/prometheus/rules/uptime.yaml` (central, on the monitor VM) | `EndpointDown` (any check failing 2 min; for password-protected endpoints such as the Traefik dashboard, module `http_401` counts only a 401 as up, so losing the auth also alerts), `TLSCertificateExpiring` (<7d), `TLSCertificateExpiryCritical` (<48h) |

Don't duplicate the chart's alerts in `homelab-rules.yaml`: every notification would arrive twice.

## 10.3 Logs: Loki + Alloy

- **Loki** (`grafana/loki` 7.3.0, `platform/loki/values.yaml`): single binary, filesystem storage
  on a 5 Gi volume, **7-day retention** (compactor). The chart's memcached caches, canary and test
  are disabled: their defaults reserve ~8 GB of memory, sized for big clusters.
- **Alloy** (`grafana/alloy` 1.14.0): one pod that tails every pod's logs through the Kubernetes API
  and records Kubernetes **events**, labelled with namespace/pod/container, and pushes to Loki.
  Config: `platform/alloy/config.alloy` (a ConfigMap built by `platform/kustomization.yaml`).

Query in Grafana → *Explore* → Loki:

```text
{namespace="mealie"} |= "error"                    # an app's errors
{namespace="longhorn-system"} |~ "(?i)fail|error"  # storage trouble
{job="loki.source.kubernetes_events"} |= "OOMKilled"
```

A second Loki datasource, **Loki (Docker hosts)** (`https://loki.hughboi.cc`, uid `loki-docker`),
reads the logs of every container on dock-prod, Athena and the monitor VM (each host's Alloy reads
Docker's json-file logs and pushes them to the central Loki; this route goes through Traefik on dock-prod). For example BIND9's query log:

```text
{container_name="bind9"} |= " query: " |= "example.com"
```

## 10.4 Uptime checks (blackbox exporter)

The blackbox exporter probes things from the outside, the way a user would. Since 2026-10-22 the
checks run on the **central** blackbox exporter on the monitor VM, outside the cluster, so they still
work when Talos is down. **All checks are in one file**,
[`apps/docker/monitoring/prometheus/uptime-targets.yaml`](../../apps/docker/monitoring/prometheus/uptime-targets.yaml)
(modules: `apps/docker/monitoring/blackbox/blackbox.yaml`; alerts: `prometheus/rules/uptime.yaml`).
To add one, add an entry and merge (the merge deploys `monitoring`):

```yaml
- targets: [https://example.hughboi.cc]
  labels: {name: Example, group: Applications, module: http_2xx}
- targets: ['10.10.10.9:22']
  labels: {name: Some box, group: Servers, module: tcp_connect}
```

The last in-cluster version (a ScrapeConfig in `platform/monitoring/uptime.yaml`) is kept in
`apps/kubernetes/talos/_sunset/uptime-checks/`. The Talos blackbox exporter (`platform/blackbox`)
still runs, but nothing scrapes it.

| Module | Passes when |
|---|---|
| `http_2xx` | HTTP(S) answers 2xx after redirects, valid TLS |
| `http_2xx_insecure` | Same, accepting self-signed certificates |
| `tcp_connect` | The port accepts a connection |
| `icmp` | The host answers ping (unprivileged ping via the `net.ipv4.ping_group_range` sysctl) |
| `dns_authoritative` | `hughboi.cc SOA` answered |
| `dns_resolve` | `cloudflare.com` resolves to a real A record (a `0.0.0.0` blocklist answer fails) |

Groups today: Servers, DNS, Applications (production Docker), Talos platform, Talos apps; 51
checks, every 30 s. Checks for hosts that are off or routes that no longer exist are commented with
the reason, not deleted.

**Grafana → Dashboards → Uptime**: Gatus-style status grid (a red cell = failed at any point in
that slot), a table with status, 1h/24h/7d uptime, response time, HTTP code and certificate
expiry, and response-time graphs. Filter by group at the top.

## 10.5 Grafana

https://grafana.talos.hughboi.cc, user `admin`, password:

```bash
kubectl -n monitoring get secret grafana-admin -o jsonpath='{.data.admin-password}' | base64 -d; echo
```

(The Secret only seeds the first start. Change the password in Grafana → *Profile*, then update
the encrypted copy with `secret.sh edit …/platform/grafana-admin.sops.yaml` so a rebuild matches.
The everyday login is **Sign in with Pocket ID** ([chapter 15](15-SSO.md)); the local admin stays as break-glass.)

**Dashboards from git:** the Grafana sidecar loads every ConfigMap labelled `grafana_dashboard: "1"`.
`platform/kustomization.yaml` builds them from the central Grafana's files in `apps/docker/monitoring/grafana/dashboards/` (one copy for both Grafanas): **DNS** (`DNS/dns-overview.json`: BIND9 health and traffic, encrypted-egress check, top names/clients, query log), the storage set from 10.7 (**Longhorn**, **PBS**, **Synology**, **TrueNAS** + *Disks*, *Temps*), **Host temperatures** and **Proxmox hosts overview**. The **Uptime** dashboard is only in the central Grafana (`grafana.hughboi.cc`). To change
a dashboard: edit it in the central Grafana, *Share → Export → JSON* over the file there, commit. UI-only edits are lost on
the next restart.

Useful built-in dashboards: *Node Exporter / Nodes*, *Kubernetes / Compute Resources / Namespace
(Pods)*, *Kubernetes / Persistent Volumes*, *Alertmanager / Overview*.

**Same folders in both Grafanas (2026-11-14).** The central Grafana (monitor VM) is the complete one; this one is the fallback. What they share sits in the same folder in both:

| Folder | central (monitor VM) | Talos (fallback) |
|---|---|---|
| Storage, DNS, Infrastructure | every file under `apps/docker/monitoring/grafana/dashboards/<folder>/` | the ones it has data for, same files, placed by the `grafana_folder` annotation in `platform/kustomization.yaml` |
| Kubernetes | the chart's Kubernetes dashboards as JSON in `grafana/dashboards/Kubernetes/`, exported by `scripts/k8s-dashboards-export.py` | straight from the kube-prometheus-stack chart (`grafana.sidecar.dashboards.annotations`) |
| Docker, Logs, Media, Proxmox, Unifi Poller | yes | no: their data only exists in the central Prometheus |

After upgrading the kube-prometheus-stack chart, run `scripts/k8s-dashboards-export.py` and commit the result, so the central Grafana's Kubernetes dashboards match the chart's. The script needs no Helm: it downloads the chart version named in `argocd/apps/kube-prometheus-stack.yaml` and writes the dashboards as plain JSON.

## 10.6 Outside the cluster

| Source | How it's collected |
|---|---|
| BIND9 (Athena) | `bind-exporter` container next to BIND9 (`apps/docker/bind9/compose.yaml`), scraped at `10.10.10.8:9119`; plus DNS uptime checks |
| Docker hosts (Athena, dock-prod) | Ubuntu's `prometheus-node-exporter` package (declared in the Ansible playbooks `setup-athena` / `core-install`), scraped by the **central** Prometheus (monitor VM; dock-prod until 2026-12-07) since 2026-10-22, not by this cluster (so a dead cluster can't hide a full disk on dock-prod) |
| Proxmox hosts (pve-srv-1 to 4) | Central Prometheus; this cluster also scrapes their node exporters as a fallback view (job `proxmox-hosts-fallback`, not remote-written) for the *Host temperatures* and *Proxmox hosts overview* dashboards |
| Proxmox VMs (`pve-exporter`) | Not collected in the cluster since 2026-11-27: `pve-exporter` runs in the central stack (monitor VM) and is scraped by the central Prometheus (`apps/docker/monitoring/pve-exporter/README.md`) |
| Production apps | HTTPS uptime checks (group *Applications*) |
| PBS, Synology, TrueNAS | `storage-exporters` app, see 10.7 |

## 10.7 Storage dashboards

Four storage systems, one Grafana folder of dashboards. Everything lives in
`apps/kubernetes/talos/apps/storage-exporters/` (exporters) and
`apps/docker/monitoring/grafana/dashboards/` (dashboards, one copy for both Grafanas). Each exporter starts fine **without** its secret;
its dashboard is just empty until you do the one-time step below.

| System | How metrics get in | Dashboard | One-time step |
|---|---|---|---|
| Longhorn | Longhorn's own metrics (`metrics.serviceMonitor` in `platform/longhorn/values.yaml`) | **Longhorn** | none |
| Proxmox Backup Server (10.10.10.6) | `pbs-exporter` asks the PBS API every scrape | **PBS** | read-only API token |
| Synology (10.10.10.15) | `snmp-exporter` polls DSM over SNMPv3 (`synology` + `if_mib` modules) | **Synology** | SNMPv3 user |
| TrueNAS | TrueNAS **pushes** Graphite to `graphite-exporter` on **10.10.30.73:9109** (Cilium LB IP); a mapping file turns it into Prometheus metrics | **TrueNAS**, **TrueNAS Disks**, **TrueNAS Temps** | Graphite exporter in the TrueNAS UI |

Secrets are typed into hidden prompts and only ever stored encrypted (SOPS). Run the commands from
`apps/kubernetes/talos/`, then commit the new `*.sops.yaml` (and the `ksops.yaml`/kustomization
lines `secret.sh` adds) in a PR. After Argo CD syncs it, restart the exporter so it reads the
secret: `kubectl -n storage-exporters rollout restart deploy/<name>`.

### PBS: read-only token

1. PBS UI (https://10.10.10.6:8007) → *Configuration → Access Control → User Management → Add*:
   user `metrics`, realm `pbs`, any long random password (never used).
2. *API Token → Add*: user `metrics@pbs`, token name `grafana`, leave *Privilege Separation* on.
   Copy the secret it shows once.
3. *Permissions → Add* **twice**, both path `/`, role **Audit**, propagate on:
   - **User Permission** for `metrics@pbs`
   - **API Token Permission** for `metrics@pbs!grafana`

   A token with privilege separation gets only what **both** it and its user have, so the token
   alone isn't enough (it then authenticates but sees 0 datastores and gets 403 on node status).
4. Store it (three hidden prompts: `metrics@pbs`, `grafana`, the secret):
   ```bash
   ./secret.sh put apps/storage-exporters storage-exporters pbs-exporter-env PBS_USERNAME PBS_API_TOKEN_NAME PBS_API_TOKEN
   ```
5. Check: Prometheus → *Targets* → `pbs-exporter` up, and `pbs_up` = 1.

### Synology: SNMPv3

1. DSM → *Control Panel → Terminal & SNMP → SNMP*: tick *Enable SNMP service*, untick SNMPv1/v2c,
   tick **SNMPv3**: a username (e.g. `prometheus`), protocol **SHA** + password, privacy **AES** +
   a different password. Apply.
2. Store it (hidden prompts for the username and both passwords):
   ```bash
   ./secret.sh snmp-v3 apps/storage-exporters storage-exporters snmp-auth synology_v3
   ```
   This writes the exporter's auth file (`auths: synology_v3: …`) as the secret's only key.
3. Check: Prometheus → *Targets* → `synology` up; `snmp_scrape_pdus_returned` > 0.

Without the secret the scrape fails with *unknown auth synology_v3*: expected until step 2.

### TrueNAS: Graphite push

1. TrueNAS → *Reporting → Exporters → Add*: type **GRAPHITE**, destination IP `10.10.30.73`,
   port `9109`, prefix **`truenas`** (the mapping needs exactly this), namespace/hostname `truenas`
   (becomes the `instance` label), *Update every* `60`. Leave *Send names instead of IDs* empty.
2. **TrueNAS 25.04 or newer** dropped most default metrics. To get them back, copy
   `netdata.conf` from [truenas-graphite-to-prometheus v2.2.1](https://github.com/Supporterino/truenas-graphite-to-prometheus)
   to `/etc/netdata/netdata.conf` on TrueNAS and `sudo systemctl restart netdata`
   (exact commands in the [TrueNAS README](../4-storage/TrueNAS/README.md)). **TrueNAS upgrades
   overwrite it: redo this after every upgrade.** Done 2026-10-22.
3. Check: Prometheus → *Graph* → `{__name__=~"truenas_.*"}` returns series within two minutes.

The mapping file (`truenas-graphite-mapping.conf`) is copied from that repo at v2.2.1. To update it,
replace the file and bump the version in its header comment.

### Object storage (later)

RustFS/MinIO expose Prometheus metrics natively: add a ServiceMonitor (or a ScrapeConfig with a
bearer token) to this app and a dashboard JSON next to the others.

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| A ServiceMonitor's target never appears | Selector only matched the release label | `*SelectorNilUsesHelmValues: false` |
| Longhorn targets "context deadline exceeded" | The Longhorn chart's NetworkPolicy | `networkPolicies.metricsScrapeSources` (chapter 6) |
| Every uptime check uses `http_2xx` | Relabel `regex: ""`: the operator drops empty strings, Prometheus then matches everything | `regex: "^$"` |
| ICMP checks fail | No raw socket permission | `net.ipv4.ping_group_range` sysctl in the blackbox pod |
| Loki chunk cache `Pending` | Chart default 8 GB memcached | Caches disabled (values) |
| `info` alerts paging you | Inhibit rules replaced by a custom config | Restate the stock inhibit rules (10.2) |
| `PodNotReady` for finished Job pods | Naive custom rule | Use the chart's `KubePodNotReady` (ignores Job pods) |
| `CPUThrottlingHigh` on a database | CPU limit too tight for bursts | Raise the limit (databases here: 1 core) |
| Alertmanager can't reach Discord/ntfy | DNS (BIND9) down | That's what the healthchecks.io dead man's switch is for |
| Storage exporter still empty after adding its secret | Pods don't reload changed secrets | `kubectl -n storage-exporters rollout restart deploy/<name>` |
| No `truenas_*` metrics | Wrong prefix, or 25.04+ without the custom `netdata.conf` | Prefix exactly `truenas`; see 10.7 |

Next: [11 · Applications](11-Apps.md)
