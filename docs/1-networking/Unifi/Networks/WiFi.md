---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# Wi-Fi

## The networks

The list is `network/unifi/wifi.tsv` (which network, on or off, speed limit), applied by `scripts/unifi-wifi.sh`. On 2026-11-27 all three were off and the U6 LR access point offline. Nothing is on Wi-Fi; the owner's devices come in through Tailscale.

| Wi-Fi name | Network | Speed limit | For |
|---|---|---|---|
| `Hughboi` | Management | none | Owner's laptop and phone |
| `Hughboi-iot` | IoT | none | Smart home devices |
| `Hughboi-guest` | Guest | `Guest` (50 Mbit/s down, 20 up) | Visitors |

A Wi-Fi network for Home (VLAN 60: gaming PC, TVs) does not exist yet.

## Set in the UI, not in git

Channel AI and WiFiman are controller settings the scripts don't cover.

### Channel AI

Settings → WiFi → Radio Manager → Channel AI

**Enable it.** Automatically selects optimal channels and adjusts TX power based on RF environment. Reduces interference and eliminates manual channel tuning. Runs periodically in the background — changes are applied during low-traffic windows.

---

### WiFiman

Settings → WiFi → WiFiman

**Enable it.** Allows the WiFiman app (iOS/Android) to discover this network for:
- WAN speed tests from the gateway
- Ping and traceroute tests
- WiFi signal analysis and channel scanning

Zero overhead. No reason to leave it off.

---

### The guest speed limit

Which Wi-Fi uses the `Guest` speed profile is in `wifi.tsv`; the profile itself (50 Mbit/s down, 20 Mbit/s up per client) is set in the UI (Settings, Profiles). It stops one guest from filling the uplink. The guest network is isolated: guests reach the internet and nothing else, not even each other.
