# Alloy, cAdvisor and the GPU exporter on dock-prod

dock-prod's monitoring agents: they collect and push to the central monitoring on the monitor VM ([`../monitoring`](../monitoring/README.md)); nothing here stores anything. Same role as [`alloy-athena`](../alloy-athena/README.md) on Athena. Until 2026-12-07 these three containers were part of the `promgraftail` stack.

| Container | Does |
|---|---|
| `alloy` | Logs → Loki (`10.10.10.12:3100`): dock-prod `/var/log/*log`, every container's json-file log, the UniFi gateway's syslog (UDP `1542` → `1515`), the AdGuard query log. Metrics → Prometheus (`10.10.10.12:9090`, remote write): scrapes the exporters below and its own metrics |
| `cadvisor` | Per-container CPU, memory, network and disk of dock-prod (job `cadvisor`, `host="dock-prod"`) |
| `intel-gpu-exporter` | Intel Arc A380 usage (job `intel_gpu`), built from `./intel-gpu-exporter` |

## What Alloy scrapes

All in `config.alloy`, with the job names, labels and sample limits the central Prometheus used when it scraped them itself:

| Job | Target | Network |
|---|---|---|
| `traefik` | `traefik:8082` (`instance="dock-prod"`) | `proxy` |
| `unifipoller` | `unifi-poller:9130` (unifi stack) | `metrics` |
| `unbound` | `unbound-exporter:9167` (adguard stack) | `metrics` |
| `intel_gpu` | `intel-gpu-exporter:8080` | `metrics` |
| `jellyfin` | `jellyfin-exporter:8080` (jellyfin stack) | `metrics` |
| `cadvisor` | `cadvisor:8080` (`host="dock-prod"`) | `metrics` |
| `alloy` | itself (`host="dock-prod"`) | — |

To add an exporter that runs on dock-prod: put its container on the `metrics` network (external, created by this stack) and add a `prometheus.scrape` block here. Nothing gets a published port.

The `metrics` network belongs to this stack, so it must be up before adguard, unifi and jellyfin start: it sorts first among them in `deploy-targets.txt`, and it is step 1b of the dock-prod rebuild order (`docs/6-docker/index.md`).

## Watched

- `up{job=...}` for each target arrives with the samples, so an exporter that stops answering still alerts (`CadvisorDown` and the like).
- If Alloy itself stops, nothing arrives at all: `LogShipperSilent` (`../monitoring/prometheus/rules/logs.yaml`) fires after 10 minutes. `LogsDropped` fires when Loki refuses or can't be reached.
- While the monitor VM is unreachable, Alloy keeps logs and samples in its WAL (`alloy_data`) and sends them when it is back, within the WAL's limits.

## Deploy

On merge, Semaphore `sops-deploy`, service `alloy-dock-prod`, Limit `dock-prod`, mode `plain` (no secrets). The GPU exporter is rebuilt on every deploy (`build: always`). Before committing a config change: `alloy fmt config.alloy` (a syntax error stops all shipping from dock-prod).

## Moved from promgraftail

The volume `alloy-dock-prod_alloy_data` started as a copy of `promgraftail_alloy_data` (Alloy's file positions), so the move neither re-sent old log lines nor skipped new ones. The old volume can be deleted once this stack has run for a day: `docker volume rm promgraftail_alloy_data`.
