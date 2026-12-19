---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Storage exporters

Numbers about the storage for Prometheus; no web page. Dashboards: Grafana, Storage. Background: [chapter 10.7](../../../../../docs/9-talos/10-Observability.md#107-storage-dashboards).

| | |
|---|---|
| `pbs-exporter.yaml` | Proxmox Backup Server: space, backups per VM, last verify. Token with the Audit role, `pbs-exporter-env.sops.yaml` |
| `snmp-exporter.yaml` | Synology over SNMPv3, read-only: disks, temperatures, volume. `snmp-auth.sops.yaml` |
| `truenas-graphite.yaml` | TrueNAS pushes to `10.10.30.73:9109` (Reporting → Exporters); turned into metrics by `truenas-graphite-mapping.conf`. No password: only TrueNAS is let in, by the policy in the same file |

- Make or replace a login: PBS with `apps/kubernetes/talos/pbs-token.sh`, the Synology with `apps/kubernetes/talos/secret.sh snmp-v3`.
