---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# Networks (VLANs)

State of the UniFi networks on 2026-11-27, taken from the controller (`scripts/unifi-audit.sh`). The same settings as files: `network/unifi/networks.tsv` and `network/unifi/dhcp.tsv`. Each network is alone in a firewall zone with the same name: [Firewall/Reference.md](../Firewall/Reference.md). What may talk to what: [Firewall/Rules.md](../Firewall/Rules.md).

## Numbering

- VLAN n is `10.10.n.0/24`. The gateway (UXG Max) is `.254` on every network.
- Main networks sit on the tens (10, 20, 30 ...). A related network goes next to its relative (WireGuard 81 next to Tailscale 80). Provisioning stays on 99.
- Everything stays under 100.
- A new network must be moved out of UniFi's built-in Internal zone into its own zone (`scripts/unifi-firewall.sh create-zone <name> <network>`), otherwise it can reach every other network in Internal.

| Network | VLAN | Subnet | In use | What is on it |
|---|---|---|---|---|
| Management | 1 (moves to 10: [#282](https://gitea.hughboi.cc/hughboi/homelab/issues/282)) | 10.10.10.0/24 | yes | Proxmox hosts, TrueNAS, PBS, every server VM (Athena, edge, auth, monitor, runner, unifi, dock-prod), the Le Potato, Synology, the switch and access point. Later the owner's laptop and phone on Wi-Fi |
| OOB | 20 | 10.10.20.0/24 | not yet | Out-of-band management (KVM, IPMI). Empty until that hardware arrives |
| Talos | 30 | 10.10.30.0/24 | yes | The Kubernetes cluster: nodes and LoadBalancer addresses |
| Storage | 40 | 10.10.40.0/24 | yes | NFS to TrueNAS from the Talos nodes and the torrent VM, MTU 9000. Hosts have no gateway here |
| IoT | 50 | 10.10.50.0/24 | not yet | Smart home devices |
| Home | 60 | 10.10.60.0/24 | not yet | Gaming PC, TVs and other household devices |
| Guest | 70 | 10.10.70.0/24 | not yet | Guest Wi-Fi, internet only |
| Tailscale | 80 | 10.10.80.0/24 | yes | The Tailscale subnet router (`tailscale-gateway`, 10.10.80.10) |
| WireGuard | 81 | 10.10.81.0/24 | paused | Fallback VPN for when Tailscale is down. Needs a public IP, which the gateway does not have (its WAN address is 10.0.0.232, behind another router). All its firewall rules are paused |
| Torrent | 90 | 10.10.90.0/24 | yes | The torrent VM (10.10.90.10, `ansible/playbooks/ubuntu/setup-torrent`): internet only, runs download jobs (qBittorrent through Mullvad later). Its downloads go to TrueNAS over its own Storage card (10.10.40.90) |
| Provisioning | 99 | 10.10.99.0/24 | not in use | Old netboot network. Kept in case network installs return. Rules paused |

The Cluster network (VLAN 20, meant for corosync) was removed on 2026-11-27. Corosync runs on 10.10.10.x and Proxmox HA is not used: Kubernetes moves workloads between worker nodes instead. VLAN 20 is now OOB.

## DHCP and DNS

One rule everywhere: the DHCP pool is `.100` to `.200`. Addresses below `.100` are fixed (set on the host, or pinned in UniFi). `.201` to `.253` is spare.

| Network | DHCP pool | DNS handed out | Why |
|---|---|---|---|
| Management | .100–.200 | 10.10.10.8 | BIND9 on Athena only: internal names. Not AdGuard |
| OOB | .100–.200 | 10.10.10.8 | Same as Management |
| Talos | .100–.200 | 10.10.10.8 | Nodes have fixed addresses and DNS in their Talos config; the pool is only for a new node's first boot |
| Storage | off | none | Fixed addresses only |
| IoT | .100–.200 | 9.9.9.9, 149.112.112.112 | Quad9. No internal names and no ad blocking needed |
| Home | .100–.200 | 9.9.9.9, 149.112.112.112 | Same |
| Guest | .100–.200 | 9.9.9.9, 149.112.112.112 | Same |
| Tailscale | .100–.200 | 10.10.10.8 | The subnet router has fixed address .10 |
| WireGuard | .10–.20 | (not in `dhcp.tsv`) | The VPN server's client range, left as it was while paused |
| Torrent | .100–.200 | 9.9.9.9, 149.112.112.112 | No internal names |
| Provisioning | .100–.200 | 9.9.9.9, 149.112.112.112 | No internal names |

These were set through the API on 2026-11-27. The script is now `scripts/unifi-dhcp.sh`, which reads `network/unifi/dhcp.tsv`. The API only accepts a network change when the whole network record is sent back.

Management has a single DNS server on purpose. A device that gets its settings from DHCP on Management cannot resolve names while Athena restarts. The servers have their own fixed DNS settings, so this only matters for laptops and phones once Wi-Fi is on.

## Fixed addresses

### Management (10.10.10.0/24)

| Address | Host |
|---|---|
| .1 – .4 | pve-srv-1 to pve-srv-4 (pinned in UniFi) |
| .5 | truenas |
| .6 | pbs |
| .8 | athena: BIND, Gitea, Semaphore |
| .9 | ns2: the Le Potato, the secondary BIND (not live yet) |
| .10 | dock-prod: what is left of Docker production |
| .11 | runner: the CI runner |
| .12 | monitor: central monitoring, ntfy |
| .13 | unifi: the UniFi controller |
| .14 | edge: Traefik, the front door |
| .16 | auth: Pocket ID, oauth2-proxy, Vaultwarden |
| .87 | synology |
| .100–.200 | DHCP (the switch and access point get theirs here) |
| .254 | gateway |

### Talos (10.10.30.0/24)

| Address | Use |
|---|---|
| .50 | Kubernetes API address (shared by the control planes) |
| .51 – .53 | talos-cp1 to talos-cp3 |
| .61 – .63 | talos-w1 to talos-w3 |
| .70 – .79 | LoadBalancer pool (Cilium): .70 syncthing, .71 Traefik, .72 AdGuard, .73 truenas-graphite, .74 Alertmanager peer |
| .100–.200 | DHCP |

A LoadBalancer address is answered by whichever node holds it, so UniFi shows it as that node's address. On 2026-11-27 talos-w3 showed as 10.10.30.74 for this reason.

### Storage (10.10.40.0/24)

| Address | Host |
|---|---|
| .5 | truenas-storage (TrueNAS's second network card) |
| .6 | pbs-storage (PBS's second network card) |
| .10 | dock-prod's second card: its Proxmox tag is 10 by mistake, so it isn't on Storage yet (#5) |
| .51 – .53, .61 – .63 | the Talos nodes' storage cards (`net1`; only Longhorn and the NFS volumes use them) |
| .90 | the torrent VM's storage card |

Hosts on Storage have no gateway on this network. A packet routed in from another network is answered out of the host's Management card and dropped, so firewall rules into Storage do nothing and there are none: [Firewall/Rules.md](../Firewall/Rules.md). MTU 9000 must be set on every device on this network: [Switching.md](Switching.md#jumbo-frames).

Proxmox host backups to PBS do not use Storage. The hosts only have Management addresses, so those jobs run over Management at MTU 1500.

### Tailscale (10.10.80.0/24)

| Address | Host |
|---|---|
| .10 | tailscale-gateway (pinned in UniFi) |

## Other settings per network

| Network | mDNS | IGMP snooping | Isolated network |
|---|---|---|---|
| Management | on | on | no |
| OOB | off | off | yes |
| Talos | on | on | no |
| Storage | off | off | no |
| IoT | on | on | no |
| Home | on | off | yes |
| Guest | off | off | yes |
| Tailscale | off | off | no |
| WireGuard | off | off | no |
| Torrent | off | off | no |
| Provisioning | off | off | no |

mDNS is only needed where devices must be discovered across networks (Home Assistant on Talos finding devices on IoT and Home). Home Assistant is not running yet; mDNS stays on for Management (laptop and phone finding TVs and speakers), Talos (where Home Assistant will run), IoT and Home. OOB does not need it and was turned off on 2026-11-27.

"Isolated network" is UniFi's own switch for blocking a network from the others. The zone firewall already blocks traffic between zones by default, so this switch changes nothing here.

## Other UniFi settings (2026-11-27)

- Teleport, Site Magic VPN and the guest portal: off.
- NetFlow: off. Nothing collects it.
- Remote syslog: on, to Alloy on dock-prod (10.10.10.10 UDP 1542, still there in 2026-12; it moves when dock-prod retires): [Security/Logging.md](../Security/Logging.md).
- Speed test: once a day at midnight since 2026-11-28 (`scripts/unifi-speedtest.sh`); it was every 4 hours.
- Local admin `homelab-api` (Site Administrator, no remote access) is the account the scripts use to make changes. The unpoller account stays read-only.

## pve-srv-1 shares one network card

TrueNAS and PBS are on both Management and Storage, but both networks share pve-srv-1's one cabled card (VLAN tags on `vmbr1`). Heavy storage traffic can slow SSH and web pages on Management. Acceptable for now; the fix is a second card for Storage.

## Hosts and VMs

The host and VM list with addresses and roles is in [MAC Reservations.md](../Assignments/MAC%20Reservations.md). VM sizes are in the OpenTofu spec: [provisioning/README.md](../../../2-proxmox/provisioning/README.md#vm-spec-table).

Athena holds Gitea and Semaphore because they must work before anything else exists: everything else is deployed by them. Gitea mirrors every push to GitHub as an off-site copy.
