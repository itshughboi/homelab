# Dependency map and blast radius

What depends on what, what breaks if a thing dies, and the order to bring things up cold.
Pairs with [BUILD.md](BUILD.md) (rebuild order), [Backup-Recovery.md](Backup-Recovery.md) and the
incident runbooks ([firewall lockout recovery](1-networking/Unifi/Firewall/Recovery.md)).

---

## The one thing to internalize

**pve-srv-1 is the single point of failure.** It hosts Athena *and* dock-prod *and* TrueNAS *and*
PBS *and* the Tailscale gateway. (The Talos cluster moved to the mini PCs on 2026-10-25.) If pve-srv-1 goes down you lose, at once:
internal DNS, Git and Semaphore, every Docker app (Traefik, AdGuard, UniFi controller, Vaultwarden,
Pocket ID), the central monitoring and alerting, the NAS, the backup server, and the Talos cluster's access to Gitea, DNS, SSO and backups (it keeps running, but can't sync, resolve hughboi.cc names, log in or back up).
Almost every recovery tool you'd reach for lives on the host that just failed.

The mini PCs (pve-srv-2/3/4) are the way out: they are a Proxmox cluster of their own and the Talos cluster is spread over them ([Roadmap Phase 2](Roadmap.md#phase-2-the-mini-pc-cluster-pve-srv-234)). Until production apps and their data move there, they don't shrink this blast radius.

What still works when pve-srv-1 is gone: the **healthchecks.io dead man's switch** (it notices the silence and alerts you; [Notifications](Notifications.md)), Discord, the private **GitHub copy** of the repo (`itshughboi/homelab-mirror`, complete and checked every 6 hours), the mini PCs themselves (each Proxmox host is on the tailnet for break-glass access: [5-security/Tailscale](5-security/Tailscale.md)), and WireGuard on the UXG gateway.

---

## Dependency graph

```mermaid
flowchart TD
    PWR["Power"] --> GW["UXG Max<br/>gateway · routing · DHCP · firewall · WireGuard"]
    PWR --> SW["USW Flex Mini<br/>L2 switching (single switch)"]
    PWR --> N1["pve-srv-1"]
    PWR --> N234["pve-srv-2 / 3 / 4<br/>(Proxmox cluster of mini PCs)"]

    GW --> SW
    SW --> N1
    SW --> N234

    N1 --> ATH["Athena VM 108"]
    N1 --> DOCK["dock-prod VM 110"]
    N1 --> MONVM["monitor VM 112"]
    N1 --> TN["TrueNAS VM 105<br/>(SSDs passed through)"]
    N1 --> PBS["PBS VM 106<br/>(HDDs passed through)"]
    N1 --> TS["Tailscale gateway VM 1000"]

    ATH --> BIND["BIND9: internal DNS"]
    ATH --> GIT["Gitea + Actions runner"]
    ATH --> SEM["Semaphore (Ansible)"]
    DOCK --> TRAEFIK["Traefik: ingress"]
    MONVM --> MON["monitoring: central Prometheus,<br/>Alertmanager, Grafana, Loki"]
    DOCK --> APPS["AdGuard, Vaultwarden, Pocket ID,<br/>ntfy, UniFi controller, apps"]

    TAL2 --> ARGO["Argo CD"]
    TAL2 --> LH["Longhorn"]
    GIT -.->|"by IP 10.10.10.8:3000"| ARGO
    GIT -.->|"deploy on merge"| SEM
    SEM -.-> DOCK
    LH -.->|"backups (paused 2026-11-30)"| TN
    N234 -.->|"VM backups"| PBS
    TAL2 -.->|"alerts, metrics (through Traefik)"| MON
    DOCK -.->|"logs, container metrics (Alloy push)"| MON
    TRAEFIK -.->|"grafana, alertmanager, loki, metrics names"| MON
    DOCK -.->|"restic, NFS"| TN
    BIND -.->|"everything resolves through it"| DOCK
    BIND -.-> TAL2
    MON -.->|"Watchdog"| HC["healthchecks.io<br/>(off-site)"]

    N234 --> TAL2["Talos cluster VMs 901-906 (VLAN 30)"]

    classDef spof fill:#3f1d1d,stroke:#f87171,color:#fecaca;
    classDef crit fill:#1f2937,stroke:#60a5fa,color:#e5e7eb;
    class N1,SW,GW,BIND spof;
    class ATH,DOCK,TN,PBS crit;
```

---

## Blast radius: "if X dies"

| Component | Host | If it fails… | SPOF? | Mitigation (have / planned) |
| --- | --- | --- | --- | --- |
| **Power** | – | Everything off; risk of unclean ZFS/etcd shutdown | ✅ | UPS + NUT graceful shutdown (planned) |
| **UXG Max** | – | No WAN, no inter-VLAN routing, no DHCP, WireGuard down | ✅ | Config backed up by UniFi; single WAN |
| **USW Flex Mini** | – | All servers lose the network | ✅ | Single switch; a bigger switch is the end goal |
| **pve-srv-1** | – | Everything in this table below this row | ✅✅ | Spread services over the mini PC cluster (planned) |
| pve-srv-2/3/4 | – | They run the Talos cluster, one control plane and one worker each. A Proxmox cluster of 3 (pve-srv-1 is not a member), quorum 2: tolerates **1** down; with two down the last one keeps its VMs running but can't change anything | – | No QDevice, by choice ([Corosync](2-proxmox/pve/Corosync.md)) |
| **BIND9** | Athena | Name resolution fails lab-wide → cascading failures | ✅ | Secondary BIND on the Le Potato (planned, #6) |
| Gitea | Athena | No pushes, no CI, no deploy-on-merge, Argo CD can't sync changes (running apps keep running) | – | The private GitHub copy `itshughboi/homelab-mirror` (read-only, complete) |
| Gitea runner (`hermes`) | runner (VM 111) | No CI checks, no deploy-on-merge, no scheduled jobs (running services keep running) | – | Rebuilt from code in minutes ([apps/docker/gitea-runner](../apps/docker/gitea-runner/README.md#build-or-rebuild)); playbooks can still run from Semaphore by hand |
| Semaphore | Athena | No Docker deploys, no playbook runs | – | Run `sops-deploy` from the Ansible CLI on Athena ([Deploy on merge](6-docker/Deploy-On-Merge.md#doing-it-by-hand-no-workflow-no-script)) |
| Traefik | dock-prod | Every `*.hughboi.cc` UI on Docker unreachable by name | ✅ | IP:port fallbacks (Gitea `:3000`, Semaphore `:3001`). Proxmox and PBS don't go through Traefik: each serves its own name and certificate ([Certificates](5-security/Certificates.md)) |
| Central monitoring (`monitoring`) | monitor (VM 112) | No metric alerts from anywhere (Docker or Talos); Grafana and Loki gone. With dock-prod down instead, Grafana and the Talos routes are unreachable by name (Traefik), but alerts still go out | ✅ | The dead man's switch fires when the Watchdog stops; the Talos Alertmanager still routes the cluster's own alerts |
| ntfy | monitor (routed by edge) | Push notifications stop | – | Discord gets warnings and worse; an uptime check alerts "ntfy down" via Discord |
| Pocket ID | dock-prod | SSO logins fail | – | Local `root@pam` logins on Proxmox/PBS; 15-min snapshots on Athena |
| AdGuard | dock-prod | Little today: per `network/unifi/dhcp.tsv` no network has it as its first DNS server (Talos and Tailscale list it second; IoT, Home and Guest ask Quad9). Moving the home network onto AdGuard is planned ([DNS-Design](1-networking/DNS-Design.md)) | – | Servers use BIND9, not AdGuard |
| UniFi controller | dock-prod | Can't *change* network config; traffic keeps flowing | – | Not in the data path |
| TrueNAS | pve-srv-1 | NFS gone: Docker media apps, restic, and the cluster's Longhorn backups and etcd snapshots | ✅ | Disks passed through = tied to pve-srv-1 |
| PBS | pve-srv-1 | No new VM backups (Docker hosts, gateway, Talos nodes); existing ones restorable once it's back | – | None: no second copy yet, the Synology datastore is not in use ([Backup-Recovery](Backup-Recovery.md)) |
| Talos cluster | pve-srv-2/3/4 (mini PCs) | Talos apps down; Docker unaffected. One control plane and one worker per host since 2026-11-07, so one mini PC down costs one etcd member and one worker: etcd keeps quorum and the cluster runs (the lost worker's pods move if memory allows). Two mini PCs down → etcd loses quorum and the Kubernetes API stops until one returns (running pods keep running) | – | Restore the VMs from PBS (daily, namespace `talos`), or rebuild from git: [opentofu/talos](../opentofu/talos/README.md) |
| Tailscale gateway | pve-srv-1 | Remote access to the home networks down | – | Every Proxmox host is on the tailnet itself (break-glass); WireGuard on the UXG |

---

## Failure modes: "if X is down, what still works?"

Design choice: **Argo CD pulls Gitea by direct IP (`http://10.10.10.8:3000`), not
`gitea.hughboi.cc`.** That bypasses Traefik *and* DNS, so cluster syncs survive a Traefik or BIND9
outage. (The deploy-on-merge workflow runs on the runner VM and calls Semaphore on Athena by IP, `http://10.10.10.8:3001`.)

| Down | Still works | Breaks |
| --- | --- | --- |
| **Traefik (dock-prod)** | Argo CD pulls · IP traffic · Talos apps on `*.talos.hughboi.cc` (the cluster has its own Traefik) | Every Docker UI by hostname |
| **BIND9 (Athena)** | Argo CD pulls · IP-addressed traffic | Hostname resolution lab-wide: web UIs, image pulls, anything using names |
| **Gitea (Athena)** | Running apps (Docker and Talos) | Pushes, CI, deploy-on-merge, Argo CD syncs. Break-glass: point Argo CD at the private GitHub copy (`itshughboi/homelab-mirror`; it needs a GitHub deploy key or token) |
| **dock-prod VM** | Athena (DNS, Git, Semaphore) · the monitor (alerts still go out by Discord) · the Talos cluster | Traefik, all Docker apps, ntfy, the Talos cluster's metrics and logs reaching the monitor (they go through Traefik) |
| **Athena VM** | Running Docker and Talos apps | DNS (!), Git, Semaphore, deploys, OpenTofu (its state is on Athena) |
| **pve-srv-1** | healthchecks.io, Discord, the GitHub mirror, WireGuard | Everything else |

---

## Cold-start order (full power-on)

Bring things up in dependency order; skipping ahead causes name-resolution and mount failures.
(This is for powering on existing machines. Building them is [BUILD.md](BUILD.md).)

1. **Power** stable.
2. **UXG Max** + **USW Flex Mini**: gateway, routing, DHCP, switching.
3. **pve-srv-1**, and the mini PCs (at least two of the three, so their cluster has quorum; pve-srv-1 is standalone and needs none).
4. **TrueNAS** (NFS must be up before anything mounts it) and **PBS**.
5. **Athena**: BIND9 first (everything resolves through it), then Gitea, Semaphore.
6. **dock-prod** and the **monitor**: on dock-prod check `mount | grep nfs` before trusting the apps, then Traefik and the rest; the monitor (central Prometheus, Alertmanager, Grafana, Loki) starts with it. The CI runner last: nothing depends on it.
7. **Talos cluster** on the mini PCs: its six VMs start with their hosts (Argo CD needs Gitea; names need BIND9; Longhorn backups and etcd snapshots need TrueNAS once they are switched back on). Building it is `opentofu/talos` → bootstrap.sh → deploy.sh ([BUILD.md](BUILD.md), Phase 9).
8. **Tailscale gateway** for remote access.

> [!NOTE] The VM start order and delays on pve-srv-1 are in git: `pve_vm_startup` in `ansible/inventories/host_vars/pve-srv-1.yaml` (Tailscale gateway, TrueNAS, Athena, dock-prod, PBS), applied by `ansible/playbooks/proxmox/vm-startup-order`. So the gateway starts first there, not last as in step 8.

---

## Recommendations to shrink the blast radius

Ordered by impact:

1. **A second copy of the backups and an off-site one**, so a site-level event isn't total (waits for the 40 TB pool; the Synology is undecided).
2. **Secondary BIND9 outside pve-srv-1** (the Le Potato, with a keepalived VIP; #6).
3. **Move apps to the mini PC Talos cluster** ([Roadmap Phase 2](Roadmap.md#phase-2-the-mini-pc-cluster-pve-srv-234)),
   keeping only the foundations on Docker.
4. **UPS + NUT** against unclean shutdowns.
5. **Tested restores** on a schedule ([Backup-Recovery](Backup-Recovery.md#the-drill)).
6. **Redundant switch**, when budget allows.

---

## Related

- [Firewall lockout recovery](1-networking/Unifi/Firewall/Recovery.md)
- [Docker network pool incident](incidents/2026-07-16-docker-network-pool.md)
- [Corosync / cluster quorum](2-proxmox/pve/Corosync.md)
- [DNS target design](1-networking/Unifi/Networks/DNS.md)
- [Network inventory (authoritative IPs/placement)](1-networking/Unifi/Assignments/MAC%20Reservations.md)
