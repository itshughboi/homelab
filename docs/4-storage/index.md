---
tags: [area/storage, type/readme]
reviewed: 2026-12-18
---

# 4. Storage

Two storage machines, both VMs on pve-srv-1 that own their disks (passed through from the host):

- **TrueNAS** (VM 105): the NAS. One pool, `The Archive` (a mirror of two 4 TB SSDs), shared over NFS to dock-prod, the Talos nodes and the torrent VM, and the home of Syncthing and FileBrowser Quantum.
- **PBS**, Proxmox Backup Server (VM 106): the backups of every VM, on its own mirror of two 8 TB HDDs.

> ▸ **Build order:** [BUILD.md](../BUILD.md), Phase 4: after Proxmox, before Athena (the folder number is not the build order).

| Page | What |
|---|---|
| [TrueNAS](TrueNAS/README.md) | The VM, the disks, the pool and the network, built once by hand; who mounts what |
| [`storage/truenas/README.md`](../../storage/truenas/README.md) | Everything inside TrueNAS from git: users, datasets and who owns them, NFS shares, snapshots, settings, apps |
| [NFS mounts on dock-prod](TrueNAS/NFS-Client-Mounts.md) | The mount list in git, and the `_netdev,nofail,hard` rule |
| [ZFS](TrueNAS/ZFS.md) | Datasets, vdevs and upkeep, briefly |
| [PBS](PBS/README.md) | The VM and its datastore, the backup and datastore jobs, tokens, certificate, login, the weekly restore drill |
| [PBS by hand](PBS/MANUAL.md) | The steps its playbooks do, for when they can't run |

What is backed up where, how long it is kept and how to restore: [Backup-Recovery.md](../Backup-Recovery.md).

## Why passthrough

Both TrueNAS and PBS get their disks straight from the host rather than as Proxmox virtual disks: ZFS then sees the real drives, does its own checksums and redundancy, and can read SMART. PBS keeps its datastore on its own disks rather than on TrueNAS over NFS, so the backups don't depend on the NAS they back up.

## The storage network (VLAN 40)

`10.10.40.0/24`, MTU 9000, no gateway: NFS between TrueNAS (`10.10.40.5`) and the clients that have a card there (the Talos nodes, the torrent VM). MTU 9000 must match end to end, or NFS stalls silently. Test from a client: `ping -M do -s 8972 10.10.40.5`. A client only on VLAN 10 uses `10.10.10.5`.

## Where it stands (2026-12-18)

- **No off-site copy.** Everything is on pve-srv-1 (PBS) or TrueNAS, a VM on the same host: one house, one host. Planned: the Synology at the parents' house (#496), PBS encryption with the key outside the lab (#342).
- **The pool is nearly full** (about 300 GB free); a 40 TB pool is coming (#497).
- **PBS is still the hand-built VM;** building it from code is written and not applied (`opentofu/pbs`, #337).
- **Phase 4:** TrueNAS and PBS move to a new host, pve-nas ([Roadmap](../Roadmap.md)).
