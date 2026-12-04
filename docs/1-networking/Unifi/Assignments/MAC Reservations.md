# Network Inventory — IPs, MACs & Placement (authoritative)

> **Single source of truth for addressing.** Every host, VM, and VIP with its IP, MAC (for
> statically-reserved devices), VLAN, and node placement lives here. Other docs link here
> rather than repeating tables — don't duplicate IPs elsewhere.
>
> **Resource sizing** (vCPU / RAM / disk) is the *other* source of truth, in the Terraform
> spec table: [2-proxmox/provisioning/README.md](../../../2-proxmox/provisioning/README.md#vm-spec-table).
>
> Client names and fixed addresses in UniFi come from `network/unifi/clients.tsv`, applied by `scripts/unifi-clients.sh` (in the UI: **Client Devices → [device] → Settings → Fixed IP Address**). Only the Proxmox hosts, the Synology and tailscale-gateway have a fixed address there; the other lines only name the client.

---

## UXG Max

| Name | MAC               |
| ---- | ----------------- |
| LAN  | 9c:05:d6:a6:14:4d |
| WAN  | 9c:05:d6:a6:14:51 |

***

## VLAN 10 — Management: Proxmox nodes

Hardware detail per node: [Inventory/](Inventory/).

> [!NOTE] Trunk NIC MACs checked 2026-10-24 (installer payload + ARP)
> The MAC and port below are each node's **cabled** 2.5 GbE port. The other port (`eno1`:
> pve-srv-2 `…:80:7c`, pve-srv-3 `…:ff:0b`, pve-srv-4 `…:f3:50`) is unused. Point UniFi's DHCP
> reservations at these MACs.

| Name      | MAC               | IP         | Trunk NIC | Hosts (VMs)                                |
| --------- | ----------------- | ---------- | --------- | ------------------------------------------ |
| pve-srv-1 | 04:7c:16:87:65:66 | 10.10.10.1 | enp42s0   | athena, dock-prod, truenas, pbs, tailscale-gateway |
| pve-srv-2 | c8:ff:bf:00:80:7d | 10.10.10.2 | enp4s0    | talos-cp1, talos-w1                        |
| pve-srv-3 | 1c:83:41:40:ff:0c | 10.10.10.3 | enp4s0    | talos-cp2, talos-w2                        |
| pve-srv-4 | c8:ff:bf:03:f3:51 | 10.10.10.4 | enp3s0    | talos-cp3, talos-w3                        |

---

## VLAN 10 — Management: VMs & services

| Name      | IP          | Node      | Role                                                                    |
| --------- | ----------- | --------- | ----------------------------------------------------------------------- |
| truenas   | 10.10.10.5  | pve-srv-1 | NAS — management NIC (web UI, SSH); also on VLAN 40                     |
| pbs       | 10.10.10.6  | pve-srv-1 | Proxmox Backup Server — management NIC; also on VLAN 40                 |
| athena    | 10.10.10.8  | pve-srv-1 | Bind9 DNS (primary), Ansible, Terraform, Gitea, Semaphore               |
| dock-prod | 10.10.10.10 | pve-srv-1 | Docker host — UniFi controller, AdGuard, app workloads; also on VLAN 40 |

AdGuard runs on dock-prod (Docker) and is the resolver for the networks that want ad blocking; BIND9 on Athena is the resolver for the servers. The k3s plan for AdGuard is retired, and the copy on the Talos cluster (`10.10.30.70`) is a second instance, not the LAN's resolver. Which network uses which: [DNS-Design](../../DNS-Design.md) (checked 2026-11-28).

Gateway for all: `10.10.10.254`.

---

## VLAN 30 — Talos cluster (on pve-srv-2/3/4)

Six Talos VMs, from [`talos/lab/nodes.txt`](../../../../talos/lab/nodes.txt) (that file is the source; the MACs are set on the VM NICs). The five lab VMs on pve-srv-1 (801 to 805, `10.10.10.51` to `.62`) are gone. Details: [9-talos](../../../9-talos/index.md).

| Name | Role          | IP          | MAC               | VM ID | Node      |
| ---- | ------------- | ----------- | ----------------- | ----- | --------- |
| cp1  | control plane | 10.10.30.51 | bc:24:11:00:09:01 | 901   | pve-srv-2 |
| cp2  | control plane | 10.10.30.52 | bc:24:11:00:09:02 | 902   | pve-srv-3 |
| cp3  | control plane | 10.10.30.53 | bc:24:11:00:09:03 | 903   | pve-srv-4 |
| w1   | worker        | 10.10.30.61 | bc:24:11:00:09:04 | 904   | pve-srv-2 |
| w2   | worker        | 10.10.30.62 | bc:24:11:00:09:05 | 905   | pve-srv-3 |
| w3   | worker        | 10.10.30.63 | bc:24:11:00:09:06 | 906   | pve-srv-4 |

| Virtual IP | IP | What |
| --- | --- | --- |
| Kubernetes API | 10.10.30.50 | Held by one control plane at a time (`Layer2VIPConfig` in `talos/lab/nodes/cp*.yaml`) |
| LoadBalancer pool | 10.10.30.70–79 | Cilium answers ARP for these: .70 Syncthing, .71 Traefik, .72 AdGuard, .73 truenas-graphite, .74 Alertmanager peer ([9-talos/02](../../../9-talos/02-Build-From-Code.md#address-plan-vlan-30-101030024)) |

---
## VLAN 10 — Misc

| Name     | MAC               | IP          | Hosts (VMs)                                                                  |
| -------- | ----------------- | ----------- | ---------------------------------------------------------------------------- |
| Synology | 90:09:d0:68:9c:8b | 10.10.10.15 | PBS Backup - offsite ready, some TrueNAS<br>dataset remote backups via rsync |

The Synology has one NIC, on Management. It is not on the Storage network and will not be: it is meant to go off-site, and its PBS datastore (`synology-pbs`) is full and paused until the data moves to TrueNAS (decided 2026-11-27).

***

## VLAN 30 — k3s (never built)

The k3s IP plan (VLAN 30 nodes, VIPs, MetalLB pool, VLAN 40 storage NICs) is retired:
[_sunset/7-k3s/IP-Plan.md](../../../_sunset/7-k3s/IP-Plan.md).

---

## VLAN 40 — Storage (no gateway, MTU 9000)

TrueNAS, PBS, and dock-prod are **dual-homed** — VLAN 10 (above) for management, VLAN 40 for storage traffic (NFS, iSCSI, jumbo frames). No gateway on the storage NIC; set matching MAC reservations for both NICs to prevent conflicts.

The Synology is not dual-homed (see VLAN 10 Misc above).

| Name    | IP         | Node      | Role |
| ------- | ---------- | --------- | ---- |
| truenas | 10.10.40.5 | pve-srv-1 | NAS — storage NIC |
| pbs     | 10.10.40.6 | pve-srv-1 | Proxmox Backup Server — storage NIC |
| dock-prod | 10.10.40.10 | pve-srv-1 | Docker host — storage NIC (jumbo NFS to TrueNAS) |

> [!NOTE] TODO(owner): the Talos nodes on pve-srv-2/3/4 (Phase 2) are planned to get a storage
> NIC on VLAN 40 (Roadmap, Phase 2: "storage VLAN 40 (MTU 9000) on the second NIC of each mini PC").
> Their VLAN 40 IPs aren't chosen yet.

---

## VLAN 80 — VPN

| Name                    | IP           | Node      | Role |
| ----------------------- | ------------ | --------- | ---- |
| tailscale-gateway       | 10.10.80.10 | pve-srv-1 | Tailscale subnet router only (MAC `bc:24:11:a6:aa:b1`, pinned in `network/unifi/clients.tsv`) |

---

## VLAN 99 — Provisioning (legacy, unused)

> Netboot was abandoned — nodes install via [a USB stick + answer server](../../../2-proxmox/provisioning/Overview.md).
> The reservation is gone: `network/unifi/clients.tsv` has UniFi forget this MAC. See the
> [post-mortem](../../../2-proxmox/provisioning/_sunset/Netboot/README.md).

| Device       | MAC               | IP          | Notes |
| ------------ | ----------------- | ----------- | ----- |
| Libre Potato | b6:c4:ec:25:85:13 | 10.10.99.99 | Former netboot server — unused |
