---
tags: [area/network, type/incident]
reviewed: 2026-12-18
---

# 2026-06-04: a firewall change locked out the whole network

Moved from `apps/docker/unifi/README.md` (written down 2026-06-04). Firewall rules blocked the UniFi controller on dock-prod, the gateway lost its controller and dropped WAN, and Proxmox and Tailscale went dark with it. The recovery procedure is in `apps/docker/unifi/MANUAL.md` (break glass); the rules that came out of it are in the README.

## Lessons

- [ ] **ALWAYS make firewall changes from unifi.ui.com**, never the local controller — the cloud portal survives a self-inflicted lockout (this is only true while WAN is up; if a rule kills WAN, even this fails).
- [ ] **Never block traffic to the controller VM (10.10.10.10)** — if the UXG Max can't reach its controller, it can cascade into WAN loss.
- [ ] **Record the UXG Max SSH device password** in Vaultwarden — would have been a faster recovery path than the console → VM → docker chain.
- [ ] **Take a manual backup before every firewall change** (this is what saved us — `autobackup` had a clean pre-change snapshot).
- [ ] Add an explicit `ALLOW MGMT → MGMT` rule above `ANY → MGMT DENY` so admin traffic within the management VLAN is never caught by the deny.
- [ ] Keep `established/related` as rule #1 in LAN IN.
