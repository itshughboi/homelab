---
tags: [area/network, type/readme]
reviewed: 2026-12-18
---

# 1. Networking

The network foundation: UniFi (VLANs, firewall, DNS, Wi-Fi, VPN, switching, security), the IP/MAC inventory, and the measured network map. Build the network first; everything else sits on top of it.

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 0 (Network)**: do this first; the whole stack sits on it.

## Start here

| Doc | What |
|---|---|
| [Network-Map.md](Network-Map.md) | The whole path from the internet to a Kubernetes pod, with measured speeds (2026-10-20) |
| [DNS-Design.md](DNS-Design.md) | Why DNS is set up the way it is: the target design and its reasoning (encrypted upstream, local validation, query logs in Grafana) |
| [Performance-Baseline.md](Performance-Baseline.md) | Measured throughput, MTU, latency and errors (2026-10-22), findings, what changes with the mini PC cluster, how to rerun the tests |

## UniFi

UniFi is configured **with scripts from git** (`scripts/unifi-*.sh`, with their data in `network/unifi/`): each one shows a plan and writes only with `--apply`, and five of the files apply themselves on merge. How to use them and what they cover: [network/unifi/README.md](../../network/unifi/README.md). Tailscale (policy, devices, DNS) the same way: [network/tailscale/README.md](../../network/tailscale/README.md). DNS records: `network/dns/hughboi.cc.tsv`. What the scripts don't cover (Wi-Fi radio settings, threat management, QoS) is still done in the UI and says so on its page.

| File | Contents |
| --- | --- |
| [Overview.md](Unifi/Overview.md) | The controller (UniFi OS Server on the `unifi` VM), how to reach it, build order, backups |
| [Networks/](Unifi/Networks/README.md) | VLAN table, DNS, Wi-Fi, VPN, switching (jumbo/STP/LACP), mDNS, QoS |
| [Firewall/](Unifi/Firewall/README.md) | Zone-based firewall rules, setup, reference, recovery |
| [Security/](Unifi/Security/README.md) | IPS, region blocking, honeypot, logging |
| [Assignments/](Unifi/Assignments/MAC%20Reservations.md) | MAC reservations, switch ports, per-host inventory |

## Tools

| File | Contents |
| --- | --- |
| [using-console-cable.md](using-console-cable.md) | Serial access to a router or switch when SSH is unavailable |

Retired here: netboot/PXE, other routers (EdgeRouter 4, OPNsense, MikroTik), UniFi through OpenTofu or Ansible, and an internal NTP source: see the [index of retired pages](../_sunset/index.md) (Network and Node install rows).
