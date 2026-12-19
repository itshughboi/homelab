---
tags: [area/network, type/decision]
reviewed: 2026-12-18
---

# 11. Nothing is exposed to the internet; Tailscale is the only way in

- **Status:** accepted
- **Date:** 2026-11-28 (policy in git)

## Context

Remote access to a homelab is usually port forwards, a reverse proxy on a public address, or a VPN. Every public port is something to defend. The gateway has no public address of its own anyway (it sits behind the ISP's router).

## Decision

No port forwards and UPnP off (`network/unifi/port-forwards.tsv`, checked hourly). Remote access is Tailscale only, through a subnet-router VM, with the access policy in git (`network/tailscale/policy.hujson`). The WireGuard server stays paused as a documented fallback.

## Consequences

- There is no public attack surface to patch against or watch.
- Remote access depends on Tailscale's coordination service; if it is down, so is remote access.
- Anything that must be reachable by other people (sharing an app) needs a new decision, not a quiet port forward.
