# 4. Storage

TrueNAS for primary NAS + NFS, Proxmox Backup Server (PBS) for VM backups. Both run on
pve-srv-1 — TrueNAS as a VM with disk passthrough, **PBS as a VM that owns its own disks**.

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 5 (Storage: TrueNAS and PBS)** — after Proxmox and the VM template, *before* Athena. (Folder number ≠ build order.)

| Doc | Contents |
| --- | --- |
| [TrueNAS/README.md](TrueNAS/README.md) | TrueNAS setup, disk passthrough, NFS exports |
| [TrueNAS/NFS-Client-Mounts.md](TrueNAS/NFS-Client-Mounts.md) | dock-prod fstab — the required `_netdev,nofail,hard` options (why bare `defaults` caused #44) |
| [TrueNAS/ZFS.md](TrueNAS/ZFS.md) | ZFS concepts, VDEV types, pool layout, maintenance |
| [TrueNAS/Networking.md](TrueNAS/Networking.md) | Bridge interface (`br0`) — the swap-friendly NIC setup |
| [PBS/README.md](PBS/README.md) | PBS VM: passthrough → local ZFS datastore; off-site to Synology (**not working**, see below) |
| [TrueNAS/Synology Rsync.md](TrueNAS/Synology%20Rsync.md) | One-time move of a dataset from TrueNAS to the Synology with rsync over SSH |

---

## Architecture

```
pve-srv-1 (physical)
    │
    ├── TrueNAS VM (disk passthrough — direct disk access)
    │       ZFS pool on 2× Samsung 870 EVO 4TB SSD
    │       NFS exports → Docker services; Longhorn backups + etcd snapshots (Talos, paused since 2026-11-30)
    │
    └── PBS VM (ID 106, installed from the PBS ISO)
            2× 8TB HDD passed through → LOCAL ZFS datastore (PBS owns its disks)
            Backup target for all VMs
            Off-site → Synology (designed; NOT working, see below)
```

> [!IMPORTANT] PBS is a VM, not an LXC, and does not use TrueNAS NFS
> PBS owns its disks directly (passthrough → local ZFS) for integrity. Off-site resilience is
> meant to come from replicating finished backups to the Synology, not from a network datastore.
> Full runbook: [PBS/README.md](PBS/README.md).

> [!WARNING] Off-site copy is NOT working (as of 2026-10-22)
> The Synology datastore isn't mounted on PBS and the Synology is ~99.5 % full, so nothing reaches
> it. Today **every backup lives on pve-srv-1** (PBS and TrueNAS are VMs on it). Details and the
> fix: [PBS/README.md § 7](PBS/README.md#7-offsite-to-synology). A new off-site target waits on
> more storage (Roadmap 1.5, issue #6).

---

## TrueNAS

### Why disk passthrough?

If Proxmox manages the disks, TrueNAS can't see raw SMART data or run its own end-to-end ZFS
checksums — you lose the integrity guarantees. Passing the disks (or HBA) straight through gives
TrueNAS bare-metal access, exactly as if it were on physical hardware. Setup +
device IDs: [TrueNAS/README.md](TrueNAS/README.md).

### Networking

Always assign IPs to a **bridge (`br0`)**, never the raw NIC — so you can swap the underlying
interface later without reconfiguring every share. Steps: [TrueNAS/Networking.md](TrueNAS/Networking.md).

### Current pool

| Pool | Disks | VDEV | Purpose |
| --- | --- | --- | --- |
| (TrueNAS) | 2× Samsung 870 EVO 4TB SSD | mirror | VM/app data, NFS exports |

ZFS concepts, VDEV trade-offs (mirror vs RAIDZ), and maintenance: [TrueNAS/ZFS.md](TrueNAS/ZFS.md).
The 2× 8TB HDDs are **not** TrueNAS — they're passed through to PBS (see PBS doc).

### NFS datasets & exports

| Dataset | Used by | Permissions |
| --- | --- | --- |
| `YT-Audios` | Tube Archivist | mapall user: root |
| `Restic` | Restic backup | owner: `hughboi:hughboi` |
| `talos` | Talos: Longhorn backups (nightly) and etcd snapshots (`talos/etcd/`, nightly, 14 days) ([9-talos/06](../9-talos/06-Storage-Longhorn.md)). **Both paused since 2026-11-30** until the new pool exists; the PBS backups of the Talos VMs stand in | Mapall user `talos` |
| `docker-volume-backups` | `ansible/playbooks/docker/volume-backup` | — |

> [!NOTE] TODO(owner): the `k3s-backups` dataset was for the k3s etcd playbook (retired,
> `ansible/playbooks/_sunset/k3s/etcd-backup/`). Does it still exist on TrueNAS, and can it go?

### Storage VLAN (VLAN 40)

> [!DANGER]
> MTU 9000 must match **end-to-end**: UniFi switch ports, Proxmox bridges, the TrueNAS bridge,
> and any VM on VLAN 40. One device at default 1500 = silent packet loss (NFS hangs, slow
> transfers). Test: `ping -M do -s 8972 10.10.40.X` (must not fragment).

---

## Proxmox Backup Server (PBS)

VM 106 with passed-through disks and a **local ZFS** datastore. Off-site replication to the
Synology is designed but **not working** (see the warning above). Full setup (passthrough, ZFS datastore, user, schedule, jobs, Synology, homepage):
**[PBS/README.md](PBS/README.md)**.

### Why PBS over plain NFS backups?

PBS uses a deduplicating chunk store — 10 VMs sharing one Ubuntu base image store that base once.
Smaller backups, faster incrementals, automatic retention.

### Backup schedule

Proxmox `Datacenter → Backup`, **snapshot** mode (no downtime), from `proxmox/backup-jobs.json`: the Docker hosts (Athena,
dock-prod) **daily 04:30**; the Talos VMs **daily 05:30** (namespace `talos`); the Tailscale gateway **weekly, Sunday 05:30**. The
job list: [Backup-Recovery.md](../Backup-Recovery.md).
**Retention is set on PBS, not in Proxmox VE**: its prune, verify and garbage-collection jobs are in `proxmox/pbs-jobs.json`.

### Testing restores (monthly)

> A backup you've never restored from is not a backup — it's a hope.

Restore a non-critical VM to a temporary VM ID, confirm it boots, delete it. This is by hand
today: no scheduled job does a restore test (the scheduled jobs are in `.gitea/workflows/scheduled.yaml`).

---

## Backup Strategy (3-2-1)

| Copy | Location | Tool | Working? |
| --- | --- | --- | --- |
| 1st | Talos app data: Longhorn replicas (2 copies, on different Talos workers) | Longhorn auto-replication | ✅ |
| 2nd | PBS **local ZFS** datastore (2× 8TB HDD on pve-srv-1); restic → TrueNAS (Longhorn backups → TrueNAS are paused since 2026-11-30, the PBS backups of the Talos VMs stand in) | PBS + Proxmox schedule; restic | ✅ (all on pve-srv-1) |
| 3rd | Off-site: **Synology** via Tailscale | PBS sync job | ❌ not working (see above) |

So today this is **not** 3-2-1: there is no off-site copy. The Talos cluster runs on pve-srv-2/3/4, so the Longhorn replicas are on the mini PCs, not on pve-srv-1 (3 workers, replica count 2: `apps/kubernetes/talos/platform/longhorn/values.yaml`; [9-talos/12](../9-talos/12-Operations.md)).
