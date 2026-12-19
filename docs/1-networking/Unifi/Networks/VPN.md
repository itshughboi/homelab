---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# VPN

Two VPN paths are available. They serve different purposes and must not share subnets.

| VPN | VLAN | Subnet | Purpose |
| --- | --- | --- | --- |
| Tailscale | 80 | 10.10.80.0/24 | Primary remote access. Agent-based, works behind CGNAT, no port forwarding needed. |
| WireGuard (UniFi) | 81 | 10.10.81.0/24 | Fallback for devices that can't run Tailscale. Requires public IP or DDNS. |

Subnets must stay distinct — both create routes and overlapping them causes routing conflicts.

---

## Tailscale (VLAN 80)

Tailscale runs as a subnet router on a dedicated VM in VLAN 80, advertising three home networks (Management, OOB, Talos) to the owner's remote devices. No port forwarding required — Tailscale punches through NAT via its coordination server.

The VM is `tailscale-gateway` (VM 1000 on pve-srv-1, `10.10.80.10`). Tailscale installation and route advertisement: `docs/5-security/Tailscale.md`. Access policy, device tags and DNS settings: `network/tailscale/README.md`.

---

## WireGuard VPN Server (VLAN 81 — requires public IP or DDNS)

> [!NOTE] Paused
> The gateway has no public IP, and every WireGuard policy in `network/unifi/firewall.yaml` is disabled, including the inbound tunnel rule. The steps below are for when it returns.

Settings → VPN → VPN Server → Create → WireGuard

1. Set listen port: **UDP 51820**
2. Set VPN subnet: **10.10.81.0/24**
3. Generate client configs from the UI — download QR code or `.conf` file
4. Add firewall rule: `External (WAN) → Gateway, UDP 51820` (allows inbound tunnel establishment)

> [!NOTE] Destination is **Gateway**, not the WireGuard zone
> The WireGuard server runs **on the UXG Max itself**, so inbound handshake traffic is destined to the *Gateway* zone. The **WireGuard** zone is the client subnet (`10.10.81.0/24`) — that's post-tunnel traffic heading inward, a different set of rules. Source is **External** (your WAN). See [Firewall/Rules.md](../Firewall/Rules.md#from-external).

Client devices connect and receive an IP from `10.10.81.0/24`. They resolve internal hostnames via Bind9 (`10.10.10.8`) — set in [DNS.md](DNS.md).

> [!NOTE]
> The `WAN → UDP 51820` firewall rule is required. Without it the UXG Max blocks all inbound connections on that port and no client can establish the tunnel.
