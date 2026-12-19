---
tags: [area/dns, type/reference]
reviewed: 2026-12-18
---

# DNS

> [!NOTE] Current design (2026-10-20)
> - **Trusted networks** (Management, OOB, Talos, Tailscale, WireGuard) use **BIND9 on Athena (`10.10.10.8`)**: authoritative for `hughboi.cc`; outside names go through its Unbound sidecar to **Quad9 over DNS-over-TLS** (nothing leaves in plain text), DNSSEC-validated, every query logged to Grafana. Config: [`apps/docker/bind9/`](../../../../apps/docker/bind9/README.md).
> - **IoT, Home, Guest, Torrent, Provisioning** (changed 2026-11-27) get **Quad9 (`9.9.9.9`, `149.112.112.112`)** from DHCP: internet names only, no internal names, no ad blocking. Management, OOB, Talos and Tailscale get BIND9 only (Talos and Tailscale lost their AdGuard fallback on 2026-12-01). Target per network: [DNS-Design](../../DNS-Design.md).
> - BIND9 never forwards to AdGuard. AdGuard forwards `hughboi.cc` to BIND9 and everything else to its own Unbound: [DNS-Design](../../DNS-Design.md#internal-names-through-adguard-forward-to-bind-never-rewrite).
> - One BIND9 today; a **secondary on the Le Potato** (zone transfers) is planned, see [BIND9 secondary](#bind9-secondary-zone-transfer).
> - **Where this is going:** encrypted upstream (Unbound → Quad9 over DNS-over-TLS), BIND9 forwarding through it, outbound DNS blocked for everything else, every query visible in Grafana. Reasoning, measurements and phases: [DNS-Design](../../DNS-Design.md).

## DNS per network

Settings → Networks → *network* → Advanced → **DHCP Name Server**: uncheck *Auto* and list the server(s), or leave *Auto* for the gateway.

| Network | DNS servers handed out | Why |
|---|---|---|
| Management | `10.10.10.8` | BIND9 only: internal names. Never AdGuard |
| OOB | `10.10.10.8` | Same as Management |
| Talos | `10.10.10.8` | Nodes set DNS in their Talos machine config; DHCP only serves a new node's first boot |
| Storage | none (DHCP off) | Fixed addresses, no gateway |
| Tailscale | `10.10.10.8` | Internal names for remote access |
| WireGuard (paused) | not in `dhcp.tsv` | Set in the VPN server when it returns |
| IoT, Home, Guest | `9.9.9.9`, `149.112.112.112` (Quad9) | Internet only. No internal names, no ad blocking needed |
| Torrent, Provisioning | `9.9.9.9`, `149.112.112.112` (Quad9) | Not in use. No internal names |

Set through the API on 2026-11-27; the values are in `network/unifi/dhcp.tsv` and applied by `scripts/unifi-dhcp.sh`. Pools and fixed addresses: [VLANs + VMs.md](VLANs%20+%20VMs.md#dhcp-and-dns).

> [!NOTE]
> BIND9 answers only the networks in the first rows above. Its allow list (`home-vlans` in `apps/docker/bind9/named.conf.options`) was cut down on 2026-11-27 to Management, OOB, Talos, Tailscale and WireGuard, plus the tailnet range and the CI containers on Athena. Every other network is refused, and the firewall blocks them from reaching it as well. Deploy changes with the `bind9-deploy` playbook.

> [!WARNING] DHCP DNS is NOT primary/failover: it's queried in parallel
> Clients do **not** use the listed resolvers in order with failover. The OS queries them in parallel / round-robin and caches whichever answers first. Consequences of mixing different resolvers in one list:
> - Listing **`9.9.9.9`** alongside internal resolvers means clients **intermittently bypass local resolution**: `*.hughboi.cc` randomly fails.
> - Listing **AdGuard (`.10`) next to BIND9** gives a client two resolvers that answer different things (AdGuard doesn't know internal names).
>
> **Rule of thumb:** every resolver handed to a given client must resolve the *same* things. Redundancy for BIND9 = a **second BIND9** (zone transfers), never BIND9 + something else.

## How each resolver works

**BIND9 (`10.10.10.8`, Athena, Docker `ubuntu/bind9:9.20-26.04_stable`):**

- Authoritative for `hughboi.cc` and `10.10.10.in-addr.arpa`, answered from its zone files.
- Everything else: `forward only` to the **Unbound sidecar** on Athena (`127.0.0.1:5335`), the only forwarder, which sends it to **Quad9 over DNS-over-TLS** on reused connections. Still validated with DNSSEC here. Explicit root trust anchors (KSK-2017 + KSK-2024) because older images only shipped KSK-2017 and the root zone is signed by KSK-2024 since 2026-10-11.
- **Query log:** every query (client, name, type) → Loki (7 days) → Grafana **DNS** dashboard (`grafana.hughboi.cc`). Pause: `docker exec bind9 rndc querylog off`.
- Who may query: `allow-query` (Management, OOB, Talos, Tailscale, WireGuard, the tailnet range, Athena's Docker networks). Zone transfers (AXFR) and dynamic updates need the **TSIG key** (`tsig-key`): unsigned ones are refused.
- `hughboi.cc` has `update-policy` (TSIG), so BIND treats it as a **dynamic zone**: hand-editing the zone file and a plain `rndc reload` silently does nothing. Use `rndc freeze <zone>`, edit, `rndc thaw <zone>`, and confirm the serial with `rndc zonestatus <zone>`. `scripts/dns-records.sh` (from `network/dns/hughboi.cc.tsv`, on merge) and ExternalDNS (Talos, `*.talos.hughboi.cc`) update records over RFC 2136 instead. The Terraform way is retired: [the BIND README](../../../../apps/docker/bind9/README.md#never-hand-edit-the-zone-file).
- Metrics: `bind-exporter` sidecar → Prometheus on the Talos cluster; uptime checks for the zone and for recursion alert if either fails.

**AdGuard (`10.10.30.70`, Talos):** the only AdGuard. No network's DHCP hands it out yet; Home gets it at step 5d of [DNS-Design](../../DNS-Design.md). It forwards `hughboi.cc` to BIND9 ([DNS-Design](../../DNS-Design.md#internal-names-through-adguard-forward-to-bind-never-rewrite)); its settings are not in git.

**Retired 2026-12-15:** the Docker AdGuard (`10.10.10.10`) and its Unbound (`10.10.10.10:5335`) on dock-prod. No network asked the AdGuard, and the Unbound was only BIND9's second forwarder, on the same Proxmox host as the first. The files are kept under `apps/docker/_sunset/adguard`.

**UXG gateway:** no network uses it as its resolver since 2026-11-27, see [Gateway encrypted DNS](#gateway-encrypted-dns-doh).

## Placement: spread across failure domains

Today the only BIND9 is a VM on **pve-srv-1** (Athena): that one host failing takes out all internal DNS. Target:

| Service | Runs on | Serves |
|---|---|---|
| BIND9 **primary** | Athena VM (pve-srv-1) | Trusted networks |
| BIND9 **secondary** | **Le Potato** (separate hardware, arm64, same Docker image) | Trusted networks: listed second in DHCP |
| AdGuard | Talos cluster (`10.10.30.70`) | Home, from step 5d |

The Talos cluster resolves through BIND9 only. If BIND9 is down, the cluster can't resolve Discord/ntfy to send alerts either: the Watchdog → healthchecks.io dead man's switch is what notices. A secondary removes that single point of failure.

## BIND9 secondary (zone transfer)

The secondary is a real BIND9 configured as `type secondary` that pulls the zones from the primary, so it's an *identical* resolver, not a second config to maintain:

- **Primary:** `also-notify { <secondary-ip>; };` on each zone so changes are pushed immediately; transfers already require the TSIG key (`allow-transfer { key "tsig-key"; };`).
- **Secondary:** per zone `type secondary; primaries { 10.10.10.8 key "tsig-key"; };`, the same options (`allow-query`, forwarders, trust anchors), and its own `bind-exporter`.
- Both forward outside names the same way, so trusted clients get the same answer from either.

## Gateway encrypted DNS (DoH)

A network left on *Auto* uses the UXG gateway as its resolver; it proxies DNS upstream over DoH with CyberSecure Encrypted DNS. Since 2026-11-27 no network is on *Auto*: Torrent and Provisioning get Quad9 from DHCP (`network/unifi/dhcp.tsv`).

**Setup:** Settings → CyberSecure → Encrypted DNS → enable

- Cloudflare-security (1.1.1.1 & 1.0.0.2)
- Quad9-doh-ip4-port443-filter-ph

## The gateway's own resolver

Settings, Internet, DNS: what the UXG Max itself uses (its updates, its calls to the controller). IPv4 only, no DoH in the UI: `9.9.9.9`, or Auto. It is separate from CyberSecure Encrypted DNS above, which proxies clients' queries and must stay off on networks that use BIND (it would bypass it).

## UniFi Content Filter

Settings → CyberSecure → Content Filter → filters for Guest and IoT → *Adblock Enabled*. IoT and Guest get Quad9 from DHCP since 2026-11-27, not AdGuard, so this filter is the only ad blocking on those networks.

## mDNS Proxy

Settings → Networks → [Network] → Advanced → mDNS

Bridges multicast DNS announcements between VLANs so Home Assistant (coming back as a Home Assistant OS VM with a card on IoT) and the owner's devices can discover smart home devices on IoT and Home.

**Current config:**
- VLANs in proxy:
	- Management (10)
	- Talos (30)
	- IoT (50)
	- Home (60)
- Scope to specific device types (Chromecast, Apple TV, Sonos), which prevents all Talos services from being announced into IoT

> [!NOTE]
> If UniFi's mDNS forwarder proves unreliable (devices disappear after a few hours), deploy an Avahi container bridged across both VLANs. It's more reliable than the built-in forwarder for complex mDNS setups.

---

## Resolved questions and earlier designs

Kept for the reasoning; none of this describes the current setup.

- **"Is my DNS chain actually legit?"** (open question in an earlier version of this page). The earlier chain was BIND9 → AdGuard → Unbound → Quad9 for everyone, with `9.9.9.9` as BIND9's fallback. Problems: every trusted query depended on AdGuard and a Docker host, filtering and recursion were tangled, and the doc described AdGuard forwarding to BIND9 when it was the other way round. **Resolved 2026-10-20:** BIND9 recurses from the root itself (validated DNSSEC, no third party sees trusted queries), and filtering is a separate service for the networks that want it.
- **Split recursion with BIND9 views** (2026-10-20, same day): a `wifi` view forwarded IoT/Guest recursion to AdGuard while serving internal zones. Replaced by giving IoT/Guest AdGuard directly, which is simpler and keeps those networks away from internal DNS entirely.
- **"I don't really want those networks talking to my network"** (IoT/Guest). Agreed: since 2026-11-27 they get Quad9 from DHCP and no firewall rule lets them reach anything internal. A smart TV that needs Jellyfin gets a specific firewall rule.
- **AdGuard conditional forwarding** (`[/hughboi.cc/]10.10.10.8` in AdGuard's upstreams) was the way to give filtered clients internal names. In use again since 2026-10-21: [DNS-Design](../../DNS-Design.md#internal-names-through-adguard-forward-to-bind-never-rewrite).
- **k3s-hosted AdGuard and BIND9 secondary** (MetalLB VIPs `10.10.30.65`, cutover checklist off dock-prod): planned for the k3s cluster, which was never built (retired). The secondary now goes on the Le Potato (separate hardware, so it survives pve-srv-1); the Docker AdGuard was retired on 2026-12-15, the Talos one remains.
