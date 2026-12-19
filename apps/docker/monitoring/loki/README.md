---
tags: [area/monitoring, type/readme]
reviewed: 2026-12-18
---

# Loki

The lab's log store, part of the monitoring stack on the monitor VM (`apps/docker/monitoring/compose.yaml`, config `loki/config.yaml`, data on the VM's data disk). It indexes only labels (host, container, unit), not the text, so it is small and fast; queries filter the text at read time. Grafana reads it through the provisioned data source `loki` (`grafana/provisioning/datasources/prometheus-loki.yaml`).

## How logs get in

- **Docker hosts:** an Alloy on each (`apps/docker/alloy-athena`, `apps/docker/alloy-dock-prod`, and `alloy` in this stack) reads every container's json-file log and the host's journal. A service only needs the standard capped `logging:` block (copy it from any compose file).
- **The other VMs** (runner, unifi, edge, auth): Alloy as a native service, `ansible/playbooks/ubuntu/log-shipper`.
- **The Talos cluster:** its Alloy pushes through the edge Traefik (`loki.hughboi.cc`, which admits only the Talos nodes).
- **BIND's query log** comes in with Athena's container logs; the Telemetry watch dashboard searches it ([Telemetry](../../../../docs/5-security/Telemetry.md)).

Every sender outside the stack goes through `loki-gate` on port 3101 and shows its own lab CA certificate (mutual TLS, [Lab CA](../../../../docs/5-security/Lab-CA.md)); the plain port 3100 stays open until the access log shows nobody on it ([monitoring README](../README.md#lokis-front-door)).

## Keeping and querying

- **Retention:** 45 days. The compactor deletes older chunks (`retention_enabled` and `retention_period: 1080h` in `loki/config.yaml`); without both, Loki keeps logs forever.
- **Storage:** the local filesystem on the monitor VM's data disk, backed up with the VM by PBS. Object storage (S3 on TrueNAS) would be the step up if it outgrows the disk.
- **Queries:** LogQL, Prometheus-like: `{container_name="bind9"} |= "SERVFAIL"` for lines, `sum by (container_name) (count_over_time({container_name=~".+"} |= "error" [1h]))` for numbers. Grafana's Explore view is the place to try them.

## Alerts from logs

Loki's ruler (`ruler` in `loki/config.yaml`, since 2026-12-18) evaluates the rules in `loki/rules/fake/` every minute and sends to the central Alertmanager, like Prometheus's alerts: same routing, same runbooks (`docs/runbooks/alerts.md`, generated from these files too). `fake` is the tenant Loki uses without authentication; the ruler reads every file in that folder. A new rule: a file or a group there, with `summary`, `description` and the comment above it, then `scripts/alerts-doc.py --add-urls` and `--write`.

The first rules: anonymous ntfy publishes and use of the plain monitoring ports (the data for the last steps of audit S-23 and S-03, #214), SSH login failures on the VMs that ship their journal, and the kernel's OOM killer. `LogShipperSilent` (a Prometheus rule) still watches the shippers themselves.

Check after a deploy: `curl -s http://10.10.10.12:3100/prometheus/api/v1/rules | jq '.data.groups[].rules[] | {name, health}'` from the monitor VM; every rule `ok`.

`ruler.storage` is the setting, not the newer top-level `ruler_storage`: Loki 3.7 ignores that one unless the Thanos object store is on.
