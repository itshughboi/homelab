# Network map

The whole path, from the internet down to a Kubernetes pod, with what was **measured** on
2026-10-20 and what slows things down. Details per layer live in the linked pages; this one is
the map.

> [!NOTE] Changed since this map was drawn (2026-11-27)
> The picture and measurements below are from 2026-10-20. Since then: the Talos cluster moved to VLAN 30 on the mini PCs, the networks were renumbered (current list: [VLANs + VMs.md](Unifi/Networks/VLANs%20+%20VMs.md)), and the Flex Mini (pve-srv-1 to 4 on its ports 1 to 4, uplink on port 5 to gateway port 4) turned out to be gigabit only, so the mini PCs link at 1 Gb/s until they move to the gateway's 2.5 GbE ports ([#283](https://gitea.hughboi.cc/hughboi/homelab/issues/283)). Current ports: [Switch_Port_Assignments.md](Unifi/Assignments/Switch_Port_Assignments.md). The WireGuard server on the gateway is paused. pve-srv-2, 3 and 4 are powered on and run the six Talos VMs (901 to 906, `talos/lab/nodes.txt`); the VMs 801 to 805 drawn on pve-srv-1 below no longer exist.

## The picture

```text
                Internet: Comcast (~390 Mbit/s down / ~18 up measured)
                Cloudflare: public hughboi.cc zone (also Let's Encrypt DNS-01)     Tailscale (remote access)
                                          │ WAN
┌─────────────────────────────────────────┴───────────────────────────────────────────────────┐
│ UXG Max  10.10.10.254 (.254 on every VLAN): routing, firewall, DHCP, WireGuard, DoH           │
│ 2.5 GbE ports:  1 Synology (trunk 10+40, MTU 9000)   2,3 free (Management)   4 → Flex Mini   5 WAN │
└─────────────────────────────────────────┬───────────────────────────────────────────────────┘
                                          │ 1 GbE  (UXG port 4 ↔ Flex Mini port 5)
┌─────────────────────────────────────────┴──────────────────┐
│ USW Flex Mini (5 × 1 GbE)   1: pve-srv-1   2–4: pve-srv-2…4  │  trunks: VLAN 10 untagged + 20, 30, 40 tagged
└─────────────────────────────────────────┬──────────────────┘   (pve-srv-2…4 are powered off)
                                          │ 1 GbE negotiated ◄── the server NIC is 2.5 GbE (RTL8125); the switch port is 1G
┌─────────────────────────────────────────┴───────────────────────────────────────────────────┐
│ pve-srv-1 "Hades": Proxmox VE 9.2, Ryzen 5 5600X (6c/12t), 96 GB RAM                          │
│ enp42s0 (MTU 9000) ─► vmbr1 (VLAN-aware, MTU 9000)   host IP 10.10.10.1 (untagged = VLAN 10)   │
│   vmbr1.10 10.10.10.111 ⚠ (VLAN-10 test: same subnet, tagged)   vmbr1.40 (Storage, 9000)               │
│                                                                                               │
│  VM (VLAN)                  IP              NIC MTU   Role                                     │
│  105 truenas  (10, 40)      10.10.10.5      9000      NAS: NFS shares, Longhorn backups        │
│  106 pbs      (10, 40)      10.10.10.6      1500/9000 Proxmox Backup Server                    │
│  108 athena   (10)          10.10.10.8      1500      BIND9 DNS, Gitea, Ansible, bind-exporter │
│  110 dock-prod(10, 10 tag)  10.10.10.10     1500      Docker production: Traefik, AdGuard, apps│
│  1000 tailscale-gw (80)     10.10.80.10     virtio    Tailscale subnet router                  │
│  801–805 talos-*  (10)      .51–.53, .61–.62 9000     Kubernetes (below)                       │
└─────────────────────────────────────────────────────────────────────────────────────────────┘
```

Inside the Talos cluster (VLAN 30, on the mini PCs pve-srv-2/3/4, since 2026-10-25):

```text
 API VIP 10.10.30.50:6443 ── Talos Layer-2 VIP, answered (ARP) by one control plane
 cp1 .51 (srv-2)  cp2 .52 (srv-3)  cp3 .53 (srv-4)    w1 .61 (srv-2)  w2 .62 (srv-3)  w3 .63 (srv-4)
 every node: KubePrism localhost:7445 → all API servers
 LoadBalancer IPs 10.10.30.70–79 ── Cilium L2 announcements (one worker answers ARP per IP, via a Lease)
     .71 Traefik (all *.talos.hughboi.cc; externalTrafficPolicy Local, one Traefik per worker)
     .70 Syncthing   .72 AdGuard   .73 TrueNAS metrics receiver   .74 Alertmanager peer
 Pods 10.244.0.0/16 (a /24 per node) ── Cilium native routing between nodes (eBPF, no tunnel)
 Services 10.96.0.0/12 ── Cilium eBPF (kube-proxy replacement)
```

## Following one request

A laptop on a trusted network (wired, or over Tailscale) opens `https://grafana.talos.hughboi.cc`:

1. **DNS:** BIND9 (`10.10.10.8`) answers `*.talos.hughboi.cc → 10.10.30.71` (the wildcard written
   by ExternalDNS). IoT, Home and Guest get Quad9 from DHCP, which doesn't know internal names, by design
   ([DNS.md](Unifi/Networks/DNS.md)).
2. **Routing:** laptop → its switch/AP → UXG Max routes into VLAN 30 if it's on another VLAN
   (firewall rules apply) → Flex Mini → **1 GbE** into the mini PC that runs the worker → `vmbr0`. Over Tailscale,
   the hop before that is the `tailscale-gateway` VM (VLAN 80).
3. **ARP:** who has 10.10.30.71? The worker holding Cilium's lease for it answers.
4. **Cilium** (eBPF) hands the connection to a Traefik pod, possibly on the other worker (routed natively).
5. **Traefik** terminates TLS (wildcard cert), matches `Host: grafana.talos…` → Service →
   Grafana pod.
6. The reply retraces the path.

Traffic between VMs on the same host (Athena ↔ dock-prod, dock-prod ↔ TrueNAS, two Talos VMs on one mini PC) **never
leaves the host**: it crosses the Linux bridge at memory speed. Anything to or from the rest of
the network (WiFi clients, the Synology, the internet, the other Proxmox hosts) shares the **one
1 GbE link**.

## Storage and backup paths

| Flow | Path | Speed limit |
|---|---|---|
| Longhorn replication (w1 ↔ w2) | Between mini PCs through the Flex Mini (VLAN 30) | **1 GbE** |
| Longhorn backups → TrueNAS NFS `10.10.40.5` | Each node's second card `net1` on VLAN 40 (since 2026-12-08); only Longhorn's pods may use it | not measured |
| TrueNAS / PBS ↔ Synology (VLAN 40, MTU 9000) | Out through enp42s0 → Flex Mini → UXG port 1 | **1 GbE** |
| Clients ↔ TrueNAS shares, Jellyfin/Immich media | Out through the uplink | **1 GbE**, and the client's own link |

## IP plan (VLAN 10, Management)

**The rule:** a machine keeps the same last number on every network it is on (TrueNAS is `.5` on Management and `10.10.40.5` on Storage), and a VM's Proxmox ID is 100 + that number (TrueNAS 105, PBS 106, Athena 108, dock-prod 110). Existing addresses are never renumbered: new machines take a free number in the right block. Hosts are named by their job (`pve-nas`), not by a running number. Blocks: `.1`–`.7` hypervisors and storage, `.8`–`.9` DNS, `.10`–`.19` service hosts, `.100`–`.200` DHCP.

| Address | Name | Use |
|---|---|---|
| .1 | pve-srv-1 | Proxmox (UI :8006): Athena, dock-prod, the Tailscale gateway, the Git runner, the monitor VM. Keeps 64 GB RAM (2×32 GB) once TrueNAS and PBS have moved. The tower is to be replaced by a smaller PC in the same role, with the same name and address. (.111 on `vmbr1.10` belongs to the "move Management to VLAN 10" test, see findings) |
| .2–.4 | pve-srv-2…4 | Proxmox cluster `homelab` (the Talos VMs) |
| .5 | truenas | TrueNAS VM (ID 105); moves to pve-nas with the same address |
| .6 | pbs | PBS VM (ID 106); moves to pve-nas with the same address |
| .7 | pve-nas | The NAS box (Proxmox, standalone, not in the cluster): runs only TrueNAS and PBS. Storage network `10.10.40.7`. 32 GB RAM (the 2×16 GB from pve-srv-1: Proxmox ~3, PBS 6–8, TrueNAS ~20; boot disk ext4/LVM, not ZFS, so only TrueNAS caches); it gets the 2×32 GB when the tower is replaced, since a mini PC takes laptop memory. Not built yet |
| .8 | athena | BIND9 (ns1), Gitea `:3000`, Semaphore |
| .9 | ns2 | Reserved: second BIND on the Le Potato (`.9` was the old, dead BIND address, so anything still pointing there works again) |
| .10 | dock-prod | Docker production, AdGuard, UniFi controller `:8443`, monitoring. Once dock-prod is retired, the address (and VM ID 110) goes to the second edge VM on pve-nas, the other half of the front door (Roadmap Phase 4) |
| .11 | runner | Gitea Actions runner VM on pve-srv-1 (ID 111), built by `opentofu/vms` |
| .12 | monitor | The monitoring VM (ID 112, `opentofu/vms`): Prometheus, Alertmanager, Grafana, Loki, moved off dock-prod. On pve-srv-1 first, moved to a box of its own later, keeping the address |
| .13 | unifi | The UniFi controller VM (ID 113, `opentofu/vms`): UniFi OS Server, UI `:11443`, device inform `:8080`. Being set up; the controller in use is still the one on dock-prod |
| .14 | edge | The edge VM (ID 114, `opentofu/vms`): Traefik only, the front door for every name (Roadmap Phase 4) |
| .15 | media | Reserved: the media VM on pve-nas (ID 115): Jellyfin and Immich, with the GPU (Roadmap Phase 4). It was the Synology's address until 2026-12-15 |
| .16 | auth | The auth VM (ID 116, `opentofu/vms`, DNS name `auth-vm`): Pocket ID, oauth2-proxy, Vaultwarden (Roadmap Phase 4). Being built |
| .69 | edge-vip | Reserved: the shared address of the two edge VMs (`.14` and, once dock-prod is retired, `.10`), held by keepalived on whichever edge is healthy. Not in use yet: until the second edge exists, every name points at `.14` |
| .87 | synology | Synology (until it moves off-site; it was .15 until 2026-12-15) |
| .100–.200 | | DHCP pool |
| .201–.253 | | Test and throwaway VMs (fixed, above the pool): pbs-test `.206` (VM 206) |
| .254 | | UXG Max gateway |

The Kubernetes addresses (API `.50`, nodes `.51–.53` and `.61–.63`, LoadBalancer pool `.70–.79`) are on the Talos network, `10.10.30.0/24`, since 2026-10-25.

Other networks (OOB 20, Talos 30, Storage 40, IoT 50, Home 60, Guest 70, Tailscale 80, WireGuard 81, Torrent 90, Provisioning 99): [VLANs + VMs.md](Unifi/Networks/VLANs%20+%20VMs.md). Switch ports: [Switch_Port_Assignments.md](Unifi/Assignments/Switch_Port_Assignments.md).

## Measurements (2026-10-20)

| Test | Result | Meaning |
|---|---|---|
| Server uplink negotiation (`ethtool enp42s0`) | **1000 Mb/s** full duplex; NIC supports 2500baseT, link partner offers up to 1000baseT | The switch port caps the server at 1 Gbit/s |
| WAN download (Athena → Cloudflare) | ~330 Mbit/s one stream, **~390 Mbit/s** four streams | Your plan is the limit (~400), not the LAN |
| WAN upload | ~18 Mbit/s | Cable-plan upload |
| Latency | gateway 0.4 ms, 1.1.1.1 16.7 ms avg | Healthy |
| VM ↔ VM through the host bridge (iperf3, Athena ↔ dock-prod) | **15 Gbit/s** | In-host traffic is never the bottleneck |
| Talos node ↔ node (host network) | **18.3 Gbit/s**, 2 retransmits | |
| Talos pod ↔ pod, Cilium VXLAN (before) | **8.7 Gbit/s, 539 retransmits** | Tunnel halved throughput; pods used MTU 9000 with no room for the 50-byte VXLAN header |
| Talos pod ↔ pod, Cilium native routing (after, same day) | **14.1 Gbit/s** | 95% of node-to-node (14.9 at that moment) |
| Jumbo frames (`ping -M do -s 8972`) | pve-srv-1 → UXG ✅, → Synology (VLAN 10) ❌ (1500 there), in-host ✅ | Flex Mini + UXG pass jumbo; VLAN 10 mixes 9000 and 1500 hosts |
| Uplink errors | 0 errors; 14k RX drops in 4.9 days (0.04%) | Fine |
| DNS, cached | 0 ms (BIND9, AdGuard, Unbound) | |
| DNS, cold lookup | BIND9 48–123 ms; AdGuard 259–305 ms; Unbound up to ~512 ms | WiFi users (AdGuard) feel cold lookups more |
| DNS, cold lookup failures (Unbound A/B, 45 names) | `do-ip6: yes` (as deployed): **17 SERVFAIL**, 0.42 s avg; `do-ip6: no`: 0 SERVFAIL, 0.20 s | See finding 6 |
| Host pressure | CPU PSI ~16% (load ~7 on 12 threads); memory 87/94 GB used, ~108 GB assigned to VMs, KSM saving ~7 GB | VMs wait for CPU; no headroom for more VMs |

## What slows the network down (ranked)

| # | Finding | Impact | Fix |
|---|---|---|---|
| 1 | **Server on a 1 GbE switch port** (Flex Mini), NIC is 2.5 GbE | Everything leaving pve-srv-1 shares 1 Gbit/s: media streaming, NAS transfers, Synology sync, backups off-host | Move the cable to **UXG Max port 2** (2.5 GbE, free) with the same trunk profile (native Management, tagged 20/30/40). Long term: a 2.5G/10G switch (USW Pro Max / Aggregation) for all hosts |
| 2 | **Host CPU and memory over-committed** | Every VM's network stack (virtio/vhost threads) waits for CPU; latency jitter under load | Right-size VMs (dock-prod 8 vCPU/32 GB, TrueNAS 32 GB), park unused apps, bring pve-srv-2…4 back for the cluster |
| 3 | ~~Tailscale gateway VM uses an emulated `rtl8139` NIC~~ **fixed 2026-11-29** (virtio) | Remote access throughput was capped far below the uplink | `opentofu/vms/imported.tf` describes it with virtio |
| 4 | ~~Cilium VXLAN + MTU mismatch~~ **fixed 2026-10-20** | Pod traffic was at half speed with retransmits | Native routing, eBPF masquerade, BBR: 8.7 → 14.1 Gbit/s |
| 5 | **Servers mix resolvers** (pve-srv-1, Athena: BIND9 + AdGuard + 9.9.9.9; dock-prod: dead `10.10.10.9` + AdGuard) | Intermittent internal-name failures, timeouts on the dead server, lookups bypassing BIND9 | Management DHCP DNS = `10.10.10.8` only; fix dock-prod's netplan (drop .9); static resolver on Proxmox/TrueNAS/PBS |
| 6 | **Unbound (behind AdGuard) fails ~1 in 3 cold lookups** (found 2026-10-20). It also tries IPv6 root/TLD servers, which dock-prod can't reach, and runs out of its send budget: SERVFAIL. 692 in 24 h, led by the root (`. NS`) itself | Random "can't be reached" on AdGuard networks (WiFi), slower cold lookups, CI downloads failing | Unbound `do-ip6: no` (A/B: 17 → 0 failures, 2× faster); `verbosity: 1` (was a 3.3 GB log). Then AdGuard optimistic caching |
| 7 | **Mixed MTU on VLAN 10** (bridge 9000 leaks into Talos/TrueNAS; Athena/dock-prod/PBS pinned 1500) | Fragile: large UDP or tunnels between them break silently | VLAN 10 guests at 1500 (Proxmox `mtu=1500` on net0, or `mtu` in the Talos `LinkConfig`); jumbo only on VLAN 40 (storage NICs) |
| 8 | **The same subnet on two host interfaces** (`vmbr1` untagged and `vmbr1.10` tagged VLAN 10 = 10.10.10.0/24, plus dock-prod's tagged-VLAN-10 NIC): the in-progress "move Management to VLAN 10" test (#282) | Two routes for one subnet; ARP can answer on the wrong interface | Finish the move (switch-port native VLAN → Management VLAN 10, host IP onto `vmbr1.10` or the untagged side, one interface per subnet) or roll the test back. Don't run both halves |
| 9 | Athena (the DNS server) gets its IP by DHCP | If DHCP is down at boot, DNS for everything is down | Static address in Athena's netplan (keep the reservation as documentation) |
| 10 | **Untagged VM NICs are trunks for every VLAN.** On a VLAN-aware bridge (`bridge-vids 2-4094`), a VM NIC without `tag=` receives every VLAN's tagged frames: Cilium on the Talos nodes drops other VLANs' mDNS/SSDP (`VLAN_FILTERED` in Hubble) | Broadcast noise everywhere, and **VLAN isolation is only as strong as each VM**: a compromised VM can add a VLAN sub-interface and join IoT, Storage, … | Give every VM NIC an access VLAN (`tag=<vlan>`), or limit with `trunks=`; finishing the Management → VLAN 10 move makes `tag=10` possible for the Management VMs. Narrow `bridge-vids` to the VLANs in use |

Security items found along the way: BIND9 allowed unauthenticated zone transfers (fixed in PR #81);
Longhorn, Hubble and Prometheus UIs have no login (forward-auth planned, runbook chapter 12).

## Re-run the measurements

```bash
# on pve-srv-1: link speed and errors
ethtool enp42s0 | grep -E 'Speed|Link partner' -A3; ip -s link show enp42s0
# path MTU (8972 = 9000 - 28 bytes of IP/ICMP header)
ping -c2 -M do -s 8972 10.10.10.254; ping -c2 -M do -s 1472 10.10.10.254
# WAN from any server
curl -s -o /dev/null -w '%{speed_download}\n' 'https://speed.cloudflare.com/__down?bytes=25000000'  # bytes/s
# VM ↔ VM: on one host `docker run --rm --network host networkstatic/iperf3 -s -p 5299 --one-off`,
#          on the other `docker run --rm --network host networkstatic/iperf3 -c <ip> -p 5299 -t 5 -P 2`
# DNS: first query = cold, second = cached
dig @10.10.10.8 example.org | grep 'Query time'
```

In the cluster: two `networkstatic/iperf3` pods pinned to w1/w2 (`nodeName`), once with
`hostNetwork: true` and once without, compare.
