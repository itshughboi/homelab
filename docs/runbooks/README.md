---
tags: [area/monitoring, type/readme]
reviewed: 2026-12-18
---

# Runbooks

What to do when something is wrong. Each runbook starts from a symptom (an alert, a failed job, a locked-out network) and ends with it fixed.

| Runbook | For |
|---|---|
| [alerts.md](alerts.md) | Every alert: what it means and what to do. Generated from the rules (`scripts/alerts-doc.py`); each notification links to its section |
| [UniFi lockout](../1-networking/Unifi/Firewall/Recovery.md) | A firewall rule cut off the network |
| [Backup-Recovery.md](../Backup-Recovery.md) | Restoring a VM, an app's data, or the whole lab |
| [Talos troubleshooting](../9-talos/14-Troubleshooting.md) | The cluster: nodes, pods, storage, certificates |
| [Talos rebuild and DR](../9-talos/13-Rebuild-DR.md) | The cluster from nothing |

The by-hand fallbacks for automation that can't run are the `MANUAL.md` files next to each README; incident write-ups (what went wrong and what changed): [docs/incidents](../incidents/README.md).
