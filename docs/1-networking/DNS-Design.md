---
tags: [area/dns, type/reference]
reviewed: 2026-12-18
---

# DNS design: encrypted, validated, under your control, visible

The goal (2026-10-20): the most secure DNS you can run while keeping control of it, with queries **encrypted** when they leave the network, and still being able to **see every query** in Grafana. This page is the target and the reasoning; [DNS](Unifi/Networks/DNS.md) describes what is configured per network today.

## The decision: recurse yourself, or forward over TLS?

A resolver can either walk the DNS tree itself (root → `.com` → `example.com`) or hand the lookup to an upstream resolver. Walking the tree can't be encrypted: root, TLD and authoritative servers only speak plain DNS on port 53. So "encrypted when it leaves" means forwarding, over DNS-over-TLS (DoT), to one upstream you choose.

| | Full recursion (until 2026-10) | **Forward over DoT to Quad9 (target)** |
|---|---|---|
| Who can read your lookups | Your ISP (plain UDP 53 to every server), plus each server for its own domain | **Only Quad9** (TLS on 853; non-profit, no IP logging, Swiss privacy law). The ISP sees TLS to 9.9.9.9 |
| Can answers be forged | DNSSEC is validated **locally** | Same: still validated locally, so Quad9 can't forge a signed answer either |
| Malware domains | Not blocked (AdGuard lists only cover WiFi) | Quad9 blocks known-malicious domains for every client |
| Cold lookup, measured (Unbound, 52 names) | 165 ms, 0 failures (after the IPv6 fix) | **131 ms, 0 failures** |
| Depends on | Nothing outside | Quad9 (two anycast addresses); `serve-expired` rides out short outages |

**Forward over DoT.** Control stays local: your resolvers, your filtering, your internal zone (it never leaves the network), your query logs, DNSSEC validation. Only the transport for outside names changes, and it's encrypted. One upstream provider, so only one party sees the stream (Cloudflare `1.1.1.2` would be the equivalent second choice).

Measured along the way:

- **IPv6 doesn't help here.** dock-prod and Athena have no IPv6 route. Unbound with `do-ip6: yes` failed 17 of 45 cold lookups (it wasted its retries on IPv6 servers); BIND 9.20 needs `-4` for the same reason. Dual-stack is a separate project (ISP prefix delegation, per-VLAN IPv6, firewall rules for v6) and wouldn't make DNS faster.
- **BIND 9.20 can forward over DoT itself** (`forwarders port 853 tls …`), but opens a new TLS session per query: 349 ms cold, and 345 ms in steady state even listed after Unbound (BIND keeps trying its slower forwarder). Its Ubuntu rock image also ships **no CA certificates** (mount the host's bundle or every lookup SERVFAILs). So BIND gets an **Unbound sidecar** instead: BIND → sidecar → Quad9 measured **151 ms**, with one reused TLS connection.

## Target

Decided 2026-12-01 (issue #96). One answer per kind of network:

| Networks | DNS they use | Filtering | DNS to the internet |
|---|---|---|---|
| Management, OOB, Talos, Tailscale, WireGuard (servers and admin) | BIND9 `10.10.10.8` only, no fallback to AdGuard | none: servers never render a web page | only to Quad9; in practice only Athena and dock-prod (the Unbounds, DoT 853) and the ACME checks (Traefik, cert-manager: plain 53 to Quad9) use it |
| Home (people's devices) | AdGuard on Talos, which asks BIND for `hughboi.cc` (step 5d below; Quad9 until then). The Docker AdGuard that was to be the second instance was retired on 2026-12-15, so what Home gets as its second server is decided at 5d | AdGuard blocklists, then Quad9's malware blocking | only to Quad9 until 5d, none after it |
| Guest, IoT, Torrent, Provisioning, Storage (untrusted or no internal names needed) | Quad9 `9.9.9.9`, `149.112.112.112`, from DHCP | Quad9's malware blocking | only to Quad9 |
| Tailscale devices (phones, laptops away) | Split DNS: `hughboi.cc` to BIND9 `10.10.10.8`; everything else their own (`network/tailscale/dns.json`) | none | their own network's rules |

Guest may move to AdGuard later for ad blocking; that needs a firewall path from Guest into Management or Talos for port 53, so it is a decision of its own.

```
 Home ───────────► AdGuard ────────────► Quad9 (DoH 443)
 (Talos)               │ hughboi.cc
                       ▼
 servers, admin ──► BIND9 (Athena :53) ──► Unbound sidecar ══DoT 853══╗
                    authoritative: hughboi.cc                          ╠══► Quad9 9.9.9.9, 149.112.112.112
                    query log → Grafana                                ║
 Guest, IoT, ... ───────────────────────────────────── 53/853 ═════════╝
```

- **Unbound is the only resolver that talks to the internet for the servers**: DoT to Quad9 with the certificate checked (`dns.quad9.net`), `forward-first: no`, DNSSEC validated, IPv4 only, prefetch + serve-expired.
- **BIND9** is the server for the trusted networks and authoritative for the internal zones; `forward only` to its Unbound sidecar on Athena, its only forwarder (dock-prod's Unbound was a second one until 2026-12-15).
- **AdGuard is for Home only.** It asks BIND for `hughboi.cc` (next section) and filters the rest. Servers never fall back to it: redundancy for BIND is the second BIND (phase 6), not an ad filter.
- **Nothing may send DNS to anything but Quad9:** one block rule per zone, "TCP/UDP 53 and 853 to anything except 9.9.9.9 and 149.112.112.112" (UniFi "match opposite" on the addresses). How and why it is built that way: "The DNS block in the firewall" below. Devices with a hard-coded `8.8.8.8` fail their lookups (Google/Nest speakers and Chromecasts are the usual ones, on IoT); a redirect to Quad9 is added only if one turns out to matter. No Wi-Fi was broadcasting when the block went in (2026-12-01), so Home, Guest and IoT devices meet it when they come back. DNS over HTTPS (443) cannot be blocked by port: accepted, and AdGuard answers Firefox's canary (`use-application-dns.net`) with NXDOMAIN.
- **Visibility:** BIND9 logs every query → Loki → Grafana **DNS** dashboard, kept 7 days; AdGuard keeps its own log for Home.
- Later, for phones and laptops: AdGuard can serve DoT/DoH on the LAN (`dns.hughboi.cc`) for Android "Private DNS" / an iOS profile.

## The DNS block in the firewall

Found 2026-12-01 (a read-only listing of every policy, built-in ones included): every zone's traffic to External ends with UniFi's built-in **Allow All Traffic**, evaluated last. The custom "Allow X -> External" policies in front of it did nothing (Talos's "web, DNS, NTP" one never restricted anything), and the controller has no API to reorder policies. So:

- The custom allows to External are **off** (`enabled: false` in `network/unifi/firewall.yaml`); turning them off changed nothing.
- Each zone gets one custom **block** policy, "Block X -> External (DNS except Quad9)": destination ports `53,853`, destination addresses Quad9 with `to_match_opposite_ips: true`. Being the only custom policy in its zone pair, it is evaluated before the built-in allow, and no ordering is needed. `scripts/unifi-firewall.sh apply` writes "match opposite" since 2026-12-01.
- Rolled out one PR at a time, each applied on merge (`unifi-apply`): the Tailscale zone first, because it can be tested without Wi-Fi: from the gateway (`10.10.80.10`) a TCP connection to `1.1.1.1:53` must fail and one to `9.9.9.9:53` must connect. Then every other zone with the same rule.
- Separate finding, not part of #96: OOB, Storage, Provisioning and WireGuard can reach the internet through the same built-in allow. Whether they should is its own decision (a "Block X -> External" per zone, same pattern).

## Who uses which resolver, and where it is set

AdGuard isn't something the servers depend on: if Talos is down, every server still resolves. Servers have no plain-text fallback (`FallbackDNS=` is empty; no `9.9.9.9`).

How it's set:

- Ubuntu servers: `ansible/playbooks/ubuntu/dns-client` (systemd-resolved `DNS=10.10.10.8`, netplan nameservers = BIND, DHCP hosts ignore the DHCP server's DNS list). It checks each host and rolls back on failure. By hand: `/etc/systemd/resolved.conf.d/dns.conf` with `DNS=10.10.10.8` and `FallbackDNS=`, the netplan file's `nameservers.addresses: [10.10.10.8]` (DHCP hosts: `dhcp4-overrides: {use-dns: false}`), `sudo netplan apply`, then `resolvectl status`.
- Proxmox hosts: the same playbook, or the UI: node → System → DNS → DNS server 1 = `10.10.10.8`, servers 2 and 3 empty.
- Containers: they inherit the host's list. Only Traefik and Homepage set `dns:`, and it's BIND.
- CI job containers (the runner VM, `runner` 10.10.10.11, since 2026-12-03): `--dns 10.10.10.8` only; their queries leave the VM as 10.10.10.11, which BIND allows (acl `home-vlans`). On Athena (until 2026-12-03) they came from Docker's 172.18.0.0/16 (acl `athena-docker`, still needed for Alloy). Until 2026-10-21 BIND refused them and they fell back to `9.9.9.9` in plain text.
- Talos nodes: `talos/lab/patches/common.yaml` `nameservers: [10.10.10.8]`.
- VLANs: `network/unifi/dhcp.tsv`, applied by `scripts/unifi-dhcp.sh` (on merge): `10.10.10.8` for Management, OOB, Talos and Tailscale; Quad9 for the rest (Home: AdGuard from step 5d).
- Tailscale: `network/tailscale/dns.json`, applied by `scripts/tailscale-dns.sh`.

The catch: Athena is now the only DNS server for the servers. A second BIND that copies the zones from Athena (phase 6, the Le Potato, outside Proxmox) removes that single point of failure. Then every server lists both.

Found while doing this (2026-10-21): Athena took its DNS list (`.8, .10, 9.9.9.9`) from DHCP, and its resolver had settled on `9.9.9.9`. Its own lookups went to Quad9 in plain text, bypassing Unbound. dock-prod listed `10.10.10.9`, which didn't exist then (it is ns2's address now).

## Internal names through AdGuard: forward to BIND, never rewrite

BIND9 is the one place internal names live (`hughboi.cc` and `*.talos.hughboi.cc`; `scripts/dns-records.sh` and ExternalDNS update it). AdGuard gets them from BIND with a **per-domain upstream**, so a WiFi client sees exactly what a server sees.

AdGuard → **Settings → DNS settings → Upstream DNS servers**, two lines, in this order:

```
[/hughboi.cc/]10.10.10.8
192.168.100.10:5335
```

The first line means "anything ending in `hughboi.cc` (and the name itself): ask BIND on Athena"; the second is Unbound for everything else. The same syntax works for any domain, and for several servers (`[/example.lan/]10.0.0.1 10.0.0.2`) or several domains (`[/a.lan/b.lan/]10.0.0.1`).

AdGuard → **Filters → Custom filtering rules**, one line:

```
@@||hughboi.cc^
```

Needed because the *HaGeZi DNS Rebind Protection* blocklist blocks any public domain that answers with a private IP (a DNS-rebinding attack looks exactly like that), and `hughboi.cc` is a public domain whose internal names answer `10.10.10.x`. Without the rule AdGuard returns `0.0.0.0` for every internal name. `@@` = allow, `||hughboi.cc^` = the domain and every subdomain; rebind protection still covers every other domain.

**Don't use DNS rewrites for internal names.** The old rewrite `*.hughboi.cc → 10.10.10.10` also caught `*.talos.hughboi.cc` and sent the Talos apps to dock-prod's Traefik instead of the Talos ingress (`10.10.10.71`), and it duplicated what BIND already holds. A rewrite only makes sense for a name BIND can't serve. Removed 2026-10-21.

Check (from any machine):

```sh
dig +short @10.10.30.70 gitea.hughboi.cc        # 10.10.10.14 (the edge Traefik), via AdGuard
dig +short @10.10.30.70 prometheus.talos.hughboi.cc   # 10.10.30.71 (Talos ingress), via AdGuard
dig +short @10.10.10.8  prometheus.talos.hughboi.cc   # same answer straight from BIND
# 0.0.0.0 from AdGuard = the allowlist rule is missing; empty = the upstream line is missing
```

## Redundancy plan: two BINDs behind one VIP (phase 6)

Decided 2026-10-21: **two BIND9 servers, one address.** (The "one AdGuard" part of that decision was replaced on 2026-11-29: Home gets two AdGuards, see Target.)

```
 servers, Tailscale ──► 10.10.10.53  (VIP, keepalived/VRRP)
                                 │ normally Athena, moves to the Le Potato if Athena stops answering
                     ┌───────────┴───────────┐
               BIND9 Athena (primary)   BIND9 Le Potato (secondary)
               zones + TSIG updates     zone copy via NOTIFY + IXFR/AXFR (TSIG)
```

- **No sync tool to manage:** a BIND secondary copies the zones itself (the primary sends NOTIFY on every change, the secondary pulls with TSIG). `scripts/dns-records.sh` and ExternalDNS keep writing to Athena only. Both servers' config lives in git like `apps/docker/bind9/`.
- **One address for clients:** keepalived on both machines holds `10.10.10.53`, normally on Athena. It moves to the Le Potato when Athena's BIND stops answering (a keepalived health check runs `dig` against the local BIND), and moves back when Athena recovers. Servers, DHCP and Tailscale list the VIP instead of a specific machine.
- AdGuard is not part of this: it serves Home only, and asks BIND (later the VIP) for `hughboi.cc`. Tailscale today: split DNS for `hughboi.cc` to `10.10.10.8` only (`network/tailscale/dns.json`); once the VIP exists: `10.10.10.53`.
- The Le Potato is outside Proxmox, so DNS survives pve-srv-1 being down.

## Phases

| # | Step | Status |
|---|---|---|
| 1 | Unbound IPv4-only (cold-lookup failures 38% → 0), verbosity 1, capped logs | ✅ PR #92, deployed 2026-10-20 |
| 2 | BIND 9.20: single view, TSIG-only zone transfers | ✅ PRs #81 + #93, deployed with `bind9-deploy` 2026-10-20 |
| 3 | Unbound → Quad9 over DoT, forward-only | ✅ PR #95, deployed 2026-10-20 (`proto.on.quad9.net` = `dot`) |
| 4 | BIND9 `forward only` via an Unbound sidecar; query log → Loki (7 days); Grafana **DNS** dashboard; uptime check that fails on plain-text egress | ✅ PR #98, deployed 2026-10-20: both resolvers' egress checks green (`dot`), query log flowing |
| 5a | Management DHCP DNS = `10.10.10.8` only (audit #8); Talos and Tailscale lose AdGuard as their second server; the useless custom allows to External off; ACME checks (Traefik, cert-manager) and the Talos AdGuard use Quad9; `unifi-firewall.sh` writes "match opposite" | Management since 2026-11-27; the rest in the PR of 2026-12-01 |
| 5b | Block rule for the Tailscale zone: DNS to anything but Quad9 (the test of the rule shape) | ✅ 2026-12-01: from the gateway 1.1.1.1:53 and 8.8.8.8:53 blocked, both Quad9 addresses open |
| 5c | The same block rule for every other zone that reaches the internet: Guest, Home, IoT, Management, OOB, Provisioning, Storage, Talos, Torrent, WireGuard | PR of 2026-12-01 |
| 5d | Home on AdGuard: both AdGuards really configured from git (the Talos ConfigMap is only a seed, copied once; its live settings were set by hand on 2026-12-01: Quad9 upstream and bootstrap) and behind a login (Talos: Pocket ID gate and DNS-only LoadBalancer `10.10.30.70`, 2026-12-02; plus a local break-glass user), firewall Home -> those two addresses on port 53 only, Home's DHCP DNS, then Home's block rule tightened to all DNS | After 5c |
| 6 | Secondary BIND9 on the Le Potato + one **DNS VIP** for both BINDs (see below) | 6a, ns2 copies the zones (`bootstrap/le-potato`, `apps/docker/bind9-secondary`, key `ns2-transfer`): built 2026-12-17, live when the board is. 6b, keepalived and the VIP `10.10.10.53`; 6c, servers, DHCP and Tailscale on the VIP: after 6a |
| 7 | AdGuard DoT/DoH for clients | Optional |

## Watch it

Grafana (`grafana.hughboi.cc`) → **DNS**: BIND9 up, queries/s, NXDOMAIN %, SERVFAIL/min, **Egress encrypted** (an uptime check per resolver asks Quad9 how the lookup arrived and fails on anything but DoT, which also alerts), queries by type, answers by result, top names, top clients, and the searchable query log (client, type, name; 7 days).

## Check it

```sh
# On Athena: the Unbound sidecar forwards over TLS, IPv4 only (it listens on Athena's loopback only)
docker exec bind9-unbound unbound-control list_forwards    # . IN forward 9.9.9.9 149.112.112.112
docker exec bind9-unbound unbound-control get_option do-ip6   # no
# From any trusted client: BIND validates and its egress is encrypted
dig @10.10.10.8 isc.org +dnssec | grep flags               # "ad" = validated
dig @10.10.10.8 dnssec-failed.org                          # SERVFAIL = validation works
dig @10.10.10.8 +short txt proto.on.quad9.net              # "dot" = Quad9 got it over DoT
```
