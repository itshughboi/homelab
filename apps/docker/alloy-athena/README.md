---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# Alloy and cAdvisor on Athena

Athena's two monitoring agents: Alloy ships the container logs, cAdvisor (added 2026-11-27) gives Prometheus the per-container numbers. The folder kept its name.

## Alloy

Collects Athena's container logs and pushes them to Loki on the monitor VM (`https://10.10.10.12:3101`, mutual TLS, straight there since 2026-12-07; before that through Traefik at `https://loki.hughboi.cc`). It replaced the Docker Loki plugin (audit S-03, `docs/audits/Audit-2026-11.md`); bind9, gitea and semaphore were converted on 2026-11-27.

- **What it reads:** `/var/lib/docker/containers/*/*-json.log`, read-only. No Docker socket.
- **What it ships:** only containers whose compose file uses the `json-file` driver with `tag` and `labels` (the block every converted service gets). Labels: `container_name`, `compose_project`, `compose_service`, `host="athena"`, `source` (stdout/stderr).
- **Deploy:** on merge, through Semaphore `sops-deploy` (`apps/docker/deploy-targets.txt`, no secrets).
- **Check:** Grafana → Explore → Loki → `{host="athena", job="docker"}`. Alloy's own log is the first stream to arrive (`container_name="alloy"`).
- **DNS:** not needed for Loki any more (it pushes to an address). The container still asks BIND9 on this host from its Docker address (172.x), which BIND9 allows (`acl "athena-docker"` in `apps/docker/bind9/named.conf.options`); until 2026-11-27 it did not, and every batch was dropped with `lookup loki.hughboi.cc ... server misbehaving`.
- **Watched:** the central Prometheus (monitor VM) scrapes this Alloy on `10.10.10.8:12345` and alerts when it is down (`LogShipperDown`) or dropping logs (`LogsDropped`), `apps/docker/monitoring/prometheus/rules/logs.yaml`.
- **Reaches Loki:** on 10.10.10.12:3101, with this host's lab CA certificate (docs/5-security/Lab-CA.md).
- **BIND** must keep `container_name="bind9"` (7-day retention rule in `monitoring/loki/config.yaml`).
- **Before committing a config change:** `alloy fmt config.alloy` (a syntax error stops all shipping from this host).

When Loki gets authentication and tenants, the `loki.write` block gains `tenant_id = "docker"` and basic auth (password as a SOPS-encrypted Docker secret); the deploy mode then changes from `plain` to `sops`.

## cAdvisor

Per-container CPU, memory, network and disk for the Grafana dashboard **Docker → Docker containers** (pick host `athena`) and the container alerts (`apps/docker/monitoring/prometheus/rules/containers.yaml`: killed for memory, restart loop, near its memory limit).

- **Same as dock-prod and monitor:** image, version and flags are a copy of the `cadvisor` service in `apps/docker/alloy-dock-prod/compose.yaml` and `apps/docker/monitoring/compose.yaml`. Change them together.
- **Scraped:** the central Prometheus (monitor VM), job `cadvisor`, target `10.10.10.8:18080`, label `host="athena"`. The port is published on the Management address only.
- **Privileged, read-only:** it needs to see every container's cgroup, so it runs privileged with the host mounted read-only. It reads nothing from the network except the scrape.
- **Check:** `up{job="cadvisor", host="athena"}` is 1; `count(container_last_seen{job="cadvisor", host="athena", name!=""})` is the number of containers on Athena.
- **Its own cost** shows on the dashboard as container `cadvisor` (memory limit 256M).
