---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# UniFi: the controller and the build order

The gateway is a UXG Max (`10.10.10.254` on every network's `.254`), with one UniFi switch and a U6 LR access point. The controller is UniFi OS Server on its own VM, `unifi` (`10.10.10.13`, built by `opentofu/vms` and `ansible/playbooks/ubuntu/setup-unifi`), since it left dock-prod in 2026-12. Its settings are files in `network/unifi/`, applied by scripts: [network/unifi/README.md](../../../network/unifi/README.md).

| Access | Address | When |
|---|---|---|
| By name | https://unifi.hughboi.cc | Day to day, through the edge Traefik. The `scripts/unifi-*.sh` scripts use it too |
| Directly | https://10.10.10.13:11443 | When the edge or DNS is down; from outside Management: `ssh -L 11443:10.10.10.13:11443 athena`, then https://localhost:11443 |
| Cloud | https://unifi.ui.com | Out of band: it keeps working through a self-inflicted firewall lockout as long as the WAN is up |
| Devices | `10.10.10.13:8080` | Where the gateway, switch and access point send their inform; not a page |

SSH to the gateway: `ssh ubnt@10.10.10.254`. A factory-reset device answers on `192.168.1.1` with `ubnt` / `ubnt`.

## Build order

Network, then its security, then services.

1. Power on the UXG Max, a laptop on LAN port 1, `192.168.1.1`: WAN by DHCP, WAN DNS `9.9.9.9`.
2. Adopt it into the controller, then let the files set the rest, each first without `--apply`: `scripts/unifi-networks.sh`, `scripts/unifi-dhcp.sh`, `scripts/unifi-firewall.sh apply`, `scripts/unifi-clients.sh`, `scripts/unifi-wifi.sh` ([networks](Networks/README.md), [firewall](Firewall/README.md)).
3. Then Proxmox ([BUILD.md](../../BUILD.md), Phase 1): nodes install from a USB stick and an answer server straight onto Management, not by network boot ([provisioning](../../2-proxmox/provisioning/Overview.md)).

Read [Firewall/Recovery.md](Firewall/Recovery.md) before the first firewall change: the zone firewall can lock out the network it is managed from.

## Backups

Settings, System, Backup: Monday, Wednesday and Friday, 12 kept (about a month), cloud sync off. They stay inside the `unifi` VM, which the daily PBS job backs up whole. Before a big change (firewall, networks, firmware), download one by hand from the same page. Everything that matters is also in `network/unifi/`, so a lost controller is rebuilt by adopting the devices and applying the files.
