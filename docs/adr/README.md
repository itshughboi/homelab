---
tags: [area/docs, type/readme]
reviewed: 2026-12-18
---

# Architecture decisions

Why the lab is built the way it is: one decision per record, in Michael Nygard's format (context, decision, consequences). How to write one: [0001](0001-record-architecture-decisions.md). How things work today is in the sections; the stories of incidents and migrations are in [history](../history/README.md).

| # | Decision | Status | Date |
|---|---|---|---|
| [1](0001-record-architecture-decisions.md) | Record architecture decisions | accepted | 2026-12-18 |
| [2](0002-talos-for-kubernetes.md) | Talos Linux for the Kubernetes cluster | accepted | 2026-10-25 |
| [3](0003-central-monitoring-outside-the-cluster.md) | Central monitoring outside the cluster | accepted | 2026-11-30 |
| [4](0004-single-purpose-vms-instead-of-dock-prod.md) | dock-prod dissolves into single-purpose VMs | accepted | 2026-12-15 |
| [5](0005-sops-and-age-for-secrets.md) | Secrets in git with SOPS and age | accepted | 2026-10-20 |
| [6](0006-unifi-from-scripts-not-opentofu.md) | UniFi configured by scripts, not OpenTofu | accepted | 2026-11-14 |
| [7](0007-pocket-id-for-sign-in.md) | Pocket ID for sign-in | accepted | 2026 |
| [8](0008-deploys-started-from-athena.md) | Deploys are started from Athena; CI holds no deploy credentials | accepted | 2026-12-12 |
| [9](0009-no-fail2ban.md) | No fail2ban | accepted | 2026-11-30 |
| [10](0010-pbs-owns-its-disks.md) | PBS owns its disks | accepted | 2026 |
| [11](0011-nothing-exposed-tailscale-only.md) | Nothing exposed; Tailscale is the only way in | accepted | 2026-11-28 |
| [12](0012-docs-structure-adrs-runbooks.md) | Docs: sections by system, ADRs, alert runbooks, tags | accepted | 2026-12-18 |

A new decision: the next number, `NNNN-title.md`, a row here, and a link from the page it changes. A reversed decision is a new record that supersedes the old one; the old one's status changes, nothing else in it.
