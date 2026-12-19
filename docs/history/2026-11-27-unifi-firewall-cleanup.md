---
tags: [area/network, type/history]
reviewed: 2026-12-18
---

# 2026-11-27: the UniFi firewall cleaned up

Moved here from `docs/1-networking/Unifi/Firewall/Rules.md` on 2026-12-18. The rules as they are now: that page and `network/unifi/firewall.yaml`.

- Added Talos -> PBS (8007) and Talos -> Synology SNMP (161/UDP); 9119 added to the Athena rule (#176).
- Removed: the duplicate WireGuard -> Gateway rule, Talos -> Storage, Talos -> IoT (Home Assistant ran on dock-prod then and was not in use), Management/Tailscale/WireGuard -> Storage, all 12 port and address groups.
- Narrowed Talos -> External from any port to 53, 80, 123, 443.
- Paused: every WireGuard rule including the inbound port, the three rules into Provisioning, and the three Torrent rules (the VM is not in use).
- Zones renamed through the API (the UI cannot): k3s -> Talos, MGMT -> Management, Wireguard -> WireGuard. Policies renamed to the pattern above.
- Networks: Cluster (VLAN 20, never used: corosync runs on 10.10.10.x and there is no Proxmox HA) replaced by OOB; Home added on 60; Guest moved from 172.69.69.0/24 (public address space) to VLAN 70; Torrent to VLAN 90. IoT hands out 9.9.9.9 for DNS.

