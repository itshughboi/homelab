---
tags: [area/network, type/reference]
---

# Switch and gateway ports

What the controller reported on 2026-11-27. The cabling is about to change ([#283](https://gitea.hughboi.cc/hughboi/homelab/issues/283)): update this page and the port names in UniFi after the move.

## Why the cabling changes

The **USW Flex Mini is gigabit only** on all five ports. The 2.5 GbE ports are on the **UXG Max** gateway. The mini PCs have 2.5 GbE network cards (the cabled one is `enp4s0`, on pve-srv-4 `enp3s0`), so a mini PC plugged into the Flex Mini links at 1 Gb/s. Forcing 2.5 Gb/s on a Flex Mini port turns negotiation off and the link drops. To get 2.5 Gb/s a host must be plugged into the gateway.

## UXG Max (ports 1–4 are 2.5 GbE)

| Port | Link | Device | Native network | Notes |
|---|---|---|---|---|
| 1 | 1 Gb/s | synology | Management | All networks tagged |
| 2 | down | none | Management | Spare. Access port: no tagged networks (set 2026-11-27) |
| 3 | down | none | Management | Spare. Access port: no tagged networks (set 2026-11-27) |
| 4 | 1 Gb/s | Uplink to USW Flex Mini (its port 5) | Management | All networks tagged. The port is set to a forced 2500 in UniFi, but the Flex Mini reports the link at 1 Gb/s. Set it back to auto when re-cabling, with someone at the rack: every host is behind this link, including the UniFi controller |
| 5 | 1 Gb/s | WAN | none | Upstream router. The gateway's WAN address is 10.0.0.232, so it has no public IP |

## USW Flex Mini (5 × 1 GbE)

| Port | Link | Device | Notes |
|---|---|---|---|
| 1 | 1 Gb/s | pve-srv-1 | VMs: truenas, pbs, athena, dock-prod, tailscale-gateway |
| 2 | 1 Gb/s | pve-srv-2 | VMs: talos-cp1, talos-w1 |
| 3 | 1 Gb/s | pve-srv-3 | VMs: talos-cp2, talos-w2 |
| 4 | 1 Gb/s | pve-srv-4 | VMs: talos-cp3, talos-w3 |
| 5 | 1 Gb/s | Uplink to UXG Max (its port 4) | |

Every Flex Mini port carries all networks (Management untagged, the rest tagged). UniFi lists some clients on "Gateway Max port 4": that is this uplink, not a direct cable.

## Access point

The U6 LR is offline and all three Wi-Fi networks are disabled: [WiFi.md](../Networks/WiFi.md).

## Controller

The UniFi controller is UniFi OS Server on its own VM (`unifi`, 10.10.10.13, `ansible/playbooks/ubuntu/setup-unifi`), at `https://unifi.hughboi.cc`. Local accounts: your own admin, `homelab-api` (Site Administrator, used by the scripts for changes) and `unifi-poller` (view-only: unpoller and the drift checks). Passwords are in Vaultwarden.
