## Wi-Fi networks

State on 2026-11-27: all three are **disabled** and the U6 LR access point is offline. Nothing is on Wi-Fi; the owner's devices come in through Tailscale.

| Wi-Fi name | Network | Speed limit | For |
|---|---|---|---|
| `Hughboi` | Management | none | Owner's laptop and phone |
| `Hughboi-iot` | IoT | none | Smart home devices |
| `Hughboi-guest` | Guest | `Guest` (50 Mbit/s down, 20 up) | Visitors |

A Wi-Fi network for Home (VLAN 60: gaming PC, TVs) does not exist yet.

---

## Channel AI

Settings → WiFi → Radio Manager → Channel AI

**Enable it.** Automatically selects optimal channels and adjusts TX power based on RF environment. Reduces interference and eliminates manual channel tuning. Runs periodically in the background — changes are applied during low-traffic windows.

---

## WiFiman Support

Settings → WiFi → WiFiman

**Enable it.** Allows the WiFiman app (iOS/Android) to discover this network for:
- WAN speed tests from the gateway
- Ping and traceroute tests
- WiFi signal analysis and channel scanning

Zero overhead. No reason to leave it off.

---

## Guest Network — Speed Limit

Settings → WiFi → `Hughboi-guest` → Advanced → WiFi Speed Limit → the `Guest` profile (50 Mbit/s down, 20 Mbit/s up per client)

**Enable per-client rate limiting.** Without it a single guest can saturate your WAN uplink.

| Direction | Recommended limit |
| --- | --- |
| Download | 50 Mbps |
| Upload | 20 Mbps |

Adjust based on your WAN speed. The goal is preventing a single guest from hogging the pipe, not degrading normal browsing.

Guest SSID is bound to VLAN — see [README.md](README.md). Client isolation is enabled; guests cannot see each other or any internal hosts.
