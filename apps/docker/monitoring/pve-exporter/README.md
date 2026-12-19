---
tags: [area/monitoring, type/readme]
---

# pve-exporter

Per-VM, per-host and storage numbers from the Proxmox API, for the Grafana dashboard **Proxmox → Proxmox VMs**. It runs on the monitor VM as part of the monitoring stack (until 2026-12-07 on dock-prod, in promgraftail).

## How it fits together

- There are two separate Proxmox installations: pve-srv-1, and the mini-PC cluster (pve-srv-2/3/4). Each needs its own API token.
- One exporter container serves both. Prometheus tells it on every scrape which host to ask (`target`) and which token to use (`module`). The exporter has no port on the host; Prometheus reaches it as `pve-exporter:9221` on the stack's network.
- `pve.yaml` holds the tokens, one module per installation: `default` for pve-srv-1 and `minipc` for the mini-PC cluster. Only the encrypted `pve.yaml.sops` is in git; sops-deploy decrypts it to `pve.yaml` on the monitor VM on every deploy.
- For a cluster, one member answers for all of them. The mini-PC cluster is asked through pve-srv-4 (10.10.10.4), the one that stays up.
- The Prometheus job is `pve` in `prometheus/prometheus.yaml`. The `instance` label is set by hand there (`pve-minipc`, `pve-srv-1.hughboi.cc`) and is what the dashboard's "Proxmox" picker shows.

## Tokens

On each installation: user `prometheus@pve`, token `dock-prod` (named after the host the exporter first ran on; the name does not matter) with privilege separation, role PVEAuditor on `/`. That is read-only: it can list and read, it cannot change, start or stop anything.

Made and rotated by a script, run from the Mac:

| Command | What it does |
|---|---|
| `scripts/pve-monitor-token.sh` | Looks only: says whether the user and token exist on each installation. |
| `scripts/pve-monitor-token.sh --apply` | Creates what is missing and writes `pve.yaml.sops`. Refuses if a token already exists, because a token's secret cannot be read back. |
| `scripts/pve-monitor-token.sh --rotate` | Deletes and recreates both tokens and rewrites `pve.yaml.sops`. |

The secrets go from Proxmox into the encrypted file without being printed. After `--apply` or `--rotate`, commit `pve.yaml.sops` and merge; the deploy puts the new file on the monitor VM and recreates the container. Between a rotate and the deploy the old tokens are already gone, so the Proxmox targets show as down for those minutes.

## Checks

- Prometheus → Status → Targets: job `pve` is up.
- `pve_up{job="pve"}` lists every host and VM of that installation.
- A 401 in `docker logs pve-exporter` means the token in `pve.yaml` is not the one on Proxmox: rotate and deploy.

## State

- 2026-11-27: both installations are scraped from here. The exporter that ran in the Talos cluster is retired (`apps/kubernetes/talos/_sunset/prometheus-pve-exporter`); its series have `job="prometheus-pve-exporter"` and are the history of pve-srv-1 before this date. Never run two exporters for the same host: duplicate series break the dashboard's joins.
