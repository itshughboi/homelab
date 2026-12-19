---
tags: [area/network, type/decision]
reviewed: 2026-12-18
---

# 6. UniFi configured by scripts against its API, not OpenTofu

- **Status:** accepted
- **Date:** 2026-11-14

## Context

The network (zones, firewall policies, VLANs, DHCP, Wi-Fi, client addresses) was set in the UniFi UI, so it could not be reviewed, rebuilt or checked for drift. OpenTofu was tried first: the UniFi providers lag behind the controller and could not express the zone-based firewall of Network 10.

## Decision

Each part of the configuration is a file in `network/unifi/` (`firewall.yaml`, `networks.tsv`, `dhcp.tsv`, `wifi.tsv`, `clients.tsv`), applied by a script that calls the controller's own API with curl and jq: a plan without `--apply`, changes only with it. Five of the files apply themselves on merge; an hourly drift check compares them with the controller.

## Consequences

- Firewall changes are reviewed in PRs and appear in the drift check if made in the UI.
- The scripts depend on an undocumented API that can change with controller upgrades; they fail loudly when it does.
- Settings the scripts don't cover (Wi-Fi radio, threat management, QoS) are still set in the UI and say so on their pages.
