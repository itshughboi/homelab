# 1. Networking

The network foundation: UniFi (VLANs, firewall, DNS, Wi-Fi, VPN, switching, security), the
IP/MAC inventory, and the measured network map. Build the network first; everything else sits
on top of it.

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 0 (Network)**: do this first; the whole stack sits on it.

## Start here

| Doc | What |
|---|---|
| [Network-Map.md](Network-Map.md) | The whole path from the internet to a Kubernetes pod, with measured speeds (2026-10-20) |
| [DNS-Design.md](DNS-Design.md) | Why DNS is set up the way it is: the target design and its reasoning (encrypted upstream, local validation, query logs in Grafana) |
| [Performance-Baseline.md](Performance-Baseline.md) | Measured throughput, MTU, latency and errors (2026-10-22), findings, what changes with the mini PC cluster, how to rerun the tests |

## UniFi

UniFi is configured **with scripts from git** (`scripts/unifi-*.sh`, with their data in `network/unifi/`): each one shows a plan and writes only with `--apply`. How to use them and what they cover: [network/unifi/README.md](../../network/unifi/README.md). Terraform is not used (the providers lag behind the controller). What the scripts do not cover yet is still done in the UI.

| File | Contents |
| --- | --- |
| [Overview.md](Unifi/Overview.md) | Controller access, bootstrap order of operations |
| [Networks/](Unifi/Networks/README.md) | VLAN table, DNS, Wi-Fi, VPN, switching (jumbo/STP/LACP), mDNS, QoS |
| [Firewall/](Unifi/Firewall/README.md) | Zone-based firewall rules, setup, reference, recovery |
| [Security/](Unifi/Security/README.md) | IPS, region blocking, honeypot, logging, hardening |
| [Assignments/](Unifi/Assignments/MAC%20Reservations.md) | MAC reservations, switch ports, per-host inventory |

## Tools

| File | Contents |
| --- | --- |
| [Using Console Cable.md](Using%20Console%20Cable.md) | Serial access to a router or switch when SSH is unavailable |

## Retired

Netboot/PXE, other routers (EdgeRouter 4, OPNsense, MikroTik), UniFi as code (Terraform, Ansible) and
an internal NTP source are retired: see the [index of retired pages](../_sunset/index.md) (Network and Node install rows).
