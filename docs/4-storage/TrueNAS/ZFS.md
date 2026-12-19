---
tags: [area/storage, type/reference]
reviewed: 2026-12-18
---

# ZFS, the short version

Background for the TrueNAS pool and the PBS datastore, both ZFS. Which disks are in which pool: [TrueNAS](README.md), [PBS](../PBS/README.md). A good long introduction: https://www.youtube.com/watch?v=Xt436NAjpZA

## Datasets and zvols

ZFS manages the disks as well as the filesystem. It stores two kinds of thing:

- **Dataset:** files. NFS and SMB shares export datasets. Everything on `The Archive` is datasets.
- **Zvol:** a block device (iSCSI, NVMe-oF, VM disks). Not used here.

## Vdevs

A pool is made of vdevs; losing any whole vdev loses the pool.

| Vdev | Disks lost without data loss | Notes |
|---|---|---|
| Mirror | all but one in the vdev | Half the raw space; the lowest latency and best random I/O; quick resilver. Both pools here are one two-disk mirror |
| RAIDZ1 | 1 | 3 to 6 disks |
| RAIDZ2 | 2 | 6 to 10 disks; the usual choice for large HDD pools |
| RAIDZ3 | 3 | 8 to 14 disks |

- Don't make a vdev too wide: wide vdevs resilver for a long time after a failure and have higher random I/O latency.
- Several smaller vdevs beat one large one for performance.
- Mirrors suit apps and databases; RAIDZ suits large media where space matters more than latency. That is the question for the 40 TB pool (#497).

## Upkeep

- **Scrub** reads every block and repairs silent corruption from the mirror copy. TrueNAS and PBS each schedule their own scrub; on the shell: `zpool scrub <pool>`, then `zpool status` for progress and results.
- **SMART:** `smartctl -a /dev/sdX` for one drive. The weekly `disk-health` scheduled job checks the drives of the four Proxmox hosts, which are the physical disks of both pools too (passed through from pve-srv-1).
- **Live I/O per vdev:** `zpool iostat -v 1`.
- **Snapshots hold space.** Deleting files frees nothing while a snapshot still references their blocks. The snapshot tasks and how long each keeps: `storage/truenas/snapshots.tsv`; `zfs list -t snapshot` shows what holds space.
- **ARC (ZFS's read cache) takes free memory by design.** Inside a VM that is fine: the VM's memory size is its limit.
