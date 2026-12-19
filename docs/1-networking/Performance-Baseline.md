---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# Network performance baseline

Measured **2026-10-22**, with pve-srv-1 the only Proxmox host running (pve-srv-2/3/4 off). Rerun the tests below after any network change (a faster uplink, VLAN 40 on dock-prod, the distributed cluster) and compare against these numbers.

## How traffic flows today

Every VM (TrueNAS, PBS, Athena, dock-prod, the Talos nodes, tailscale-gateway) runs on **pve-srv-1**. Traffic between two VMs never leaves the host: it crosses the `vmbr1` bridge in memory. Only traffic to something *outside* pve-srv-1 (the Synology, the gateway and internet, your laptop, Tailscale) goes through the host's **one physical port**:

| | |
|---|---|
| Physical uplink | `enp42s0`, Realtek **RTL8125 2.5GbE**, linked at **1 Gb/s**, MTU 9000 |
| Other NIC | `enp5s0` (RTL8111, 1 Gb/s), no link |
| Bridge | `vmbr1`: VLAN-aware (2-4094), MTU 9000, management `10.10.10.1` |
| VLAN 40 (storage) | TrueNAS `10.10.40.5` and PBS `10.10.40.6`, MTU 9000. dock-prod not yet (#5) |

## Results

| Test | Result | Verdict |
|---|---|---|
| VM ↔ VM (Athena ↔ dock-prod), iperf3 4 streams | **17-20 Gbit/s**, 5-28 retransmits | ✅ bridge in memory |
| Talos pod → dock-prod (Cilium) | **16-17 Gbit/s**, ~8-11k retransmits / 5 s | ✅ see note 1 |
| dock-prod → Talos pod | **18 Gbit/s**, ~55 retransmits | ✅ |
| Talos pod w1 → pod w2 (Longhorn replication path) | **14 Gbit/s**, 1.5k retransmits | ✅ |
| TrueNAS NFS read (5 GB file, direct I/O) | **452 MB/s** (~3.6 Gbit/s) | ✅ SSD mirror over a virtual link |
| Synology SMB read (17 GB file, direct I/O) | **113-115 MB/s** (~920 Mbit/s) | ⚠️ the full 1 Gb/s uplink |
| Internet download (4 parallel streams) | **~440 Mbit/s** (one stream from Europe: 118) | ✅ |
| Internet upload | **19 Mbit/s** | ⚠️ ISP plan (asymmetric) |
| Latency: gateway / Athena / 1.1.1.1 / 9.9.9.9 | 0.42 / 0.20 / 13.7 / 33.1 ms, 0% loss | ✅ |
| DNS (BIND 10.10.10.8; the Docker AdGuard 10.10.10.10 was measured too, retired 2026-12-15) | 0-1 ms (cached) | ✅ |
| Path MTU 1500 between all hosts | ok everywhere | ✅ |
| Jumbo (9000) pve-srv-1 → gateway through the switch | ok | ✅ the switch passes jumbo frames |
| Jumbo to the Synology | fails | ✅ expected: the Synology is MTU 1500 |
| NIC errors (dock-prod, Athena, pve-srv-1) | 0 errors; pve-srv-1 `rx_dropped` 19,758 / 79.8 M packets | ✅ see note 2 |
| TCP retransmits since boot | dock-prod 0.004 %, Athena 0.007 % | ✅ |
| Tailscale | UDP ok, stable mapping, all peers direct (nearest DERP Denver) | ✅ |
| NFS mounts on dock-prod | all `hard`, TCP, 1 MB rsize/wsize; 2 on NFSv3, 7 on NFSv4.2 | ⚠️ mixed versions |

**Note 1, retransmits from pods:** Cilium's bandwidth manager uses **BBR** congestion control, which probes past the available bandwidth on purpose and accepts some retransmits. Throughput is full and the receiver shows no drops, so this is expected. Hosts (CUBIC) show almost none.

**Note 2, pve-srv-1 `rx_dropped`:** about one per 30 seconds whether idle or under load, with zero hardware errors (CRC, missed, FIFO) and the RX ring not overflowing. The kernel counts frames it has no handler for (other VLANs, unused protocols) as dropped. Harmless.

## Findings

1. **One 1 Gb/s port carries everything outside pve-srv-1.** The Synology, the internet, Tailscale and every client on the LAN share it. One Synology stream (a concert in Jellyfin, a copy) already fills it, so a backup or big download at the same time competes. The NIC can do **2.5 Gb/s**: it's linked at 1 Gb/s, so the switch port is 1 Gb/s or negotiated down. Check the port in UniFi (*Devices → switch → Ports*).
2. **Jumbo frames aren't used where they'd help yet.** dock-prod reaches TrueNAS at `10.10.10.5` over MTU 1500 (inside the host, so it's still fast). VLAN 40 for dock-prod is #5. The TrueNAS ↔ PBS VLAN 40 path couldn't be tested from inside (no shell on either).
3. **pve-srv-1 has a leftover second address**, `vmbr1.10` = `10.10.10.111/24`, labelled `#TESTING` in `/etc/network/interfaces`. Two interfaces on the same subnet means two routes for 10.10.10.0/24 and ARP answers from both: fragile if anything changes. Remove the `vmbr1.10` block, then `ifreload -a`, unless something uses `.111` (nothing in the repo does).
4. **Upload is 19 Mbit/s.** It limits Jellyfin/Immich away from home over Tailscale (a few streams at most) and any off-site backup. The off-site Synology plan already does the first full sync on site; keep doing that.
5. **NFS versions are mixed** on dock-prod (Jellyfin on v3, the rest on v4.2). Both work; pick one (v4.2) when the mounts move to VLAN 40.
6. **The tailscale-gateway VM uses an emulated `rtl8139` NIC** (VM 1000). It's slow (100 Mb/s class) and costs CPU. Change it to `virtio` (*Hardware → Network Device → Model*, needs a VM restart) if anything routes through it.
7. **dock-prod's hostname is still `ubnt-prod`** (it shows that way in Tailscale and logs). Cosmetic.

## Future: the distributed cluster (pve-srv-2/3/4)

Today all heavy traffic stays inside one host. With the cluster spread over three mini PCs, it moves onto the wire:

- **Longhorn replication** writes every block to 2-3 nodes over the network. On 1 Gb/s that's ~110 MB/s per volume at best, shared with everything else. Use the mini PCs' **2.5 GbE** ports and a switch that does 2.5G.
- **Storage on its own port:** the mini PCs have two NICs. Put VLAN 40 (Longhorn, NFS to TrueNAS) with **MTU 9000** on one, and management, apps and Corosync on the other.
- **Corosync** wants low latency more than bandwidth; a saturated shared link can make nodes drop out of quorum. The `vmbr1.20` sub-interface is already there for its own ring.
- **pve-srv-1 becomes the bottleneck:** TrueNAS, PBS, Athena and dock-prod stay on it, so everything the cluster sends to them crosses pve-srv-1's single port. Upgrade that port to 2.5G first (finding 1), and consider a second link for storage.

## Rerun the tests

All by hand; nothing to install on the hosts (iperf3 runs in a throwaway container or pod).

```bash
# 1. Path MTU from a host: 1472 = 1500-byte packet, 8972 = 9000-byte packet, -M do = don't fragment
ping -c2 -M do -s 1472 10.10.10.5
ping -c2 -M do -s 8972 10.10.10.5    # "message too long" = this host's own MTU is 1500

# 2. Throughput between hosts: server on dock-prod, client on Athena (and -R for the reverse)
ssh dock-prod 'docker run -d --rm --name iperf-srv --network host networkstatic/iperf3 -s -p 5299'
ssh athena    'docker run --rm --network host networkstatic/iperf3 -c 10.10.10.10 -p 5299 -t 5 -P 4'
ssh dock-prod 'docker rm -f iperf-srv'

# 3. From a Talos pod on a given worker (Pod Security: non-root, no capabilities)
kubectl run iperf --rm -i --restart=Never --image=networkstatic/iperf3 --overrides='{"spec":{"nodeName":"w1",
  "securityContext":{"runAsNonRoot":true,"runAsUser":1000,"seccompProfile":{"type":"RuntimeDefault"}},
  "containers":[{"name":"iperf","image":"networkstatic/iperf3","args":["-c","10.10.10.10","-p","5299","-t","5","-P","4"],
  "securityContext":{"allowPrivilegeEscalation":false,"capabilities":{"drop":["ALL"]}}}]}}'

# 4. Storage reads without the page cache (iflag=direct), on dock-prod
dd if=/mnt/truenas/jellyfin/<big file> of=/dev/null bs=4M count=500 iflag=direct   # TrueNAS NFS
dd if=/mnt/jellyfin/Concerts/<big file> of=/dev/null bs=4M count=250 iflag=direct  # Synology SMB

# 5. Errors and retransmits
ip -s link show ens18                                  # errors / dropped
nstat -az TcpOutSegs TcpRetransSegs                    # retransmit % = Retrans / Out
ssh root@10.10.10.1 'ethtool enp42s0 | grep -E "Speed|Duplex"; ethtool -S enp42s0 | grep -iE "err|miss|crc"'

# 6. Internet (Cloudflare refuses curl's default user agent)
curl -A Mozilla/5.0 -o /dev/null -w '%{speed_download}\n' 'https://speed.cloudflare.com/__down?bytes=50000000'
```


## Mini-PC Talos cluster (2026-10-25)

Measured with `talos/lab/scripts/net-audit.sh` on the OpenTofu-built cluster (6 VMs on pve-srv-2/3, VLAN 30), right after the move from pve-srv-1. Re-run it after any network change.

| Path | Result | vs the pve-srv-1 lab (one host) |
|---|---|---|
| Pod → pod, **different mini PCs** (Longhorn replication) | **0.93 Gbit/s**, 0-237 retransmits | was 14 Gbit/s in memory: now the 1 GbE cable at line rate (~15× slower) |
| Pod → pod, same mini PC | **13.6-14.4 Gbit/s** | same as before |
| dock-prod (pve-srv-1) → cluster LoadBalancer | **0.82 Gbit/s**, ~650 retransmits | routed through the UniFi gateway (VLAN 10 → 30) |
| Latency, different mini PCs, idle | **0.35-0.40 ms**, jitter 0.06-0.14 ms, 0% loss | ~0.1-0.3 ms |
| Latency, same link saturated by iperf3 | **1.5-1.6 ms**, jitter 0.2 ms | no bufferbloat |
| dock-prod → node | 0.65 ms, jitter 0.11 ms | |
| Pods → internet (1.1.1.1) | 11.5-14.7 ms, jitter 1.9-2.5 ms, 0% loss | |

**Every link negotiates 1 Gbit/s**, including pve-srv-1's 2.5 GbE port and the mini PCs' 2.5 GbE I226-V ports: the switch ports are 1 GbE. Bandwidth, not latency, is the limit.

**Transfer estimates across the cable** (~117 MB/s): 1 GB ≈ 9 s, 10 GB ≈ 1.5 min, a full 100 GB Longhorn disk rebuild ≈ 15 min. A 2.5 GbE switch would make cross-host traffic ~2.5× faster with no other change. MTU: pve-srv-1 runs 9000, the mini PCs 1500 (the VLAN 40 storage link with MTU 9000 is still to do).
