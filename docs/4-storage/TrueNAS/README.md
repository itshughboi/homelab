---
tags: [area/storage, type/readme]
reviewed: 2026-12-18
---

# TrueNAS

The NAS: one pool, `The Archive`, shared over NFS to dock-prod, the Talos nodes and the torrent VM, and the home of two TrueNAS apps (Syncthing, FileBrowser Quantum). TrueNAS SCALE 25.10 in VM 105 on pve-srv-1.

**Two halves, built differently:**

- **The VM, the disks, the pool and the network cards** are built once by hand (this page): an appliance, not OpenTofu. Rebuild only after losing the VM.
- **Everything configured inside it** (service users, datasets and their access entries, NFS shares, snapshot tasks, system settings, the apps) comes from files in git, applied by scripts: [`storage/truenas/README.md`](../../../storage/truenas/README.md). Nothing is made in the web UI; the few things still by hand are listed there.

| | |
|---|---|
| **VM** | 105 on pve-srv-1, made by hand |
| **Admin** | `truenas_admin` (web UI); the scripts sign in over SSH as `hughboi` ([how](../../../storage/truenas/README.md#how-it-talks-to-truenas)) |
| **Pool** | `The Archive`: one mirror of 2× Samsung 870 EVO 4 TB SSD, about 300 GB free (2026-12-08). A 40 TB pool is coming (#497) |
| **Management** | `10.10.10.5` (VLAN 10): web UI, SSH, the NFS mounts of dock-prod |
| **Storage** | `10.10.40.5` (VLAN 40, MTU 9000, no gateway): NFS for the Talos nodes and the torrent VM |
| **Web UI** | https://truenas.hughboi.cc through the edge Traefik (`apps/docker/edge/dynamic/routes.yaml`); https://10.10.10.5 directly when the edge is down |

> [!CAUTION] The pool name has a space
> ZFS can't rename a pool, so it stays `The Archive`. Escape the space as `\040` in `/etc/fstab` (no quotes there) and quote it everywhere else (Kubernetes NFS `path:`, scripts). On TrueNAS, datasets are at `/mnt/The Archive/<dataset>`.

> [!IMPORTANT] After every TrueNAS upgrade: copy `netdata.conf` again
> An upgrade replaces `/etc/netdata/netdata.conf` with the stock one, which drops most of the metrics the Grafana TrueNAS dashboards use. Graphite keeps sending, so nothing errors; the dashboards just thin out. Keep `v2.2.1` below matched to the mapping file `apps/kubernetes/talos/apps/storage-exporters/truenas-graphite-mapping.conf`; the exporter side is [Talos runbook 10.7](../../9-talos/10-Observability.md#107-storage-dashboards).

In TrueNAS, System, Shell:

```sh
curl -fsSL -o /tmp/netdata.conf https://raw.githubusercontent.com/Supporterino/truenas-graphite-to-prometheus/v2.2.1/netdata.conf
```

```sh
sudo cp /tmp/netdata.conf /etc/netdata/netdata.conf && sudo systemctl restart netdata
```

## Build the VM (once, by hand)

Do it after the network (VLANs 10 and 40) exists and before anything that uses storage.

1. **VM.** Create VM 105 on pve-srv-1 in the Proxmox UI, boot the TrueNAS SCALE ISO, install to a small boot disk, set the `truenas_admin` password (Vaultwarden).
2. **Disks.** Only the two Samsung SSDs go to TrueNAS; the two 8 TB HDDs belong to PBS ([PBS](../PBS/README.md)). On pve-srv-1, always by-id, never `/dev/sdX`:

   ```sh
   ls -l /dev/disk/by-id/ | grep -i samsung
   ```

   ```sh
   qm set 105 --scsi1 /dev/disk/by-id/ata-Samsung_SSD_870_EVO_4TB_S6PJNJ0W401496L
   ```

   ```sh
   qm set 105 --scsi2 /dev/disk/by-id/ata-Samsung_SSD_870_EVO_4TB_S6PJNJ0W401500P
   ```

   For SMART inside TrueNAS, append `,serial=<serial>` to each `scsiN:` line in `/etc/pve/qemu-server/105.conf`. Check: both SSDs under Storage, Disks.
3. **Pool.** Storage, Create Pool: `The Archive`, the two SSDs as one mirror. Check: `zpool status` shows the mirror `ONLINE`. Why a mirror, and ZFS upkeep: [ZFS.md](ZFS.md).
4. **Network.** Put each address on a bridge, never on the raw card, so a card can be swapped without touching the shares: System, Network, Interfaces; edit the card and remove its address, Save (not Test Changes); Add Interface, type Bridge, name `br0`, the same address, member the original card. Two of them:
   - `br0`: `10.10.10.5/24`, VLAN 10, the default gateway.
   - the storage bridge: `10.10.40.5/24`, VLAN 40, MTU 9000, no gateway.

   MTU 9000 has to match end to end: this bridge, the Proxmox bridge `vmbr1.40` and its parent `vmbr1`, the UniFi VLAN 40 ports and every client's VLAN 40 card. One device at 1500 means silent NFS stalls. Check from a VLAN 40 client: `ping -M do -s 8972 10.10.40.5` must not fragment.
5. **Everything else from git**, in this order, each first without `--apply` to read the plan: `scripts/truenas-users.sh`, `scripts/truenas-datasets.sh`, `scripts/truenas-nfs.sh`, `scripts/truenas-snapshots.sh`, `scripts/truenas-settings.sh`, `scripts/truenas-apps.sh` ([`storage/truenas/README.md`](../../../storage/truenas/README.md)). The data itself comes back from wherever it survived: the pool's disks if they did, otherwise backups ([Backup-Recovery.md](../../Backup-Recovery.md)).

## Who mounts what

| Client | Over | Defined in |
|---|---|---|
| dock-prod | `10.10.10.5` (its storage card is on VLAN 10 by mistake, #5) | [NFS-Client-Mounts.md](NFS-Client-Mounts.md) |
| Talos nodes (Longhorn backups and etcd snapshots in `talos`; RomM, Paperless, Grimmory) | `10.10.40.5`, through each node's VLAN 40 card | the apps' PersistentVolumes in `apps/kubernetes/talos/apps/`, Longhorn's backup target in `apps/kubernetes/talos/platform/longhorn/` |
| torrent VM (its archiver apps) | `10.10.40.5` from `10.10.40.90` | `ansible/playbooks/ubuntu/setup-torrent` |

Which hosts may mount each share, and who they act as there: `storage/truenas/nfs-shares.tsv`. A client only on VLAN 10 must use `10.10.10.5`: VLAN 40 has no gateway.

## Datasets

The list, their owners and what is still to move to the ownership rule: [`storage/truenas/README.md`](../../../storage/truenas/README.md#the-rule-who-owns-what), and the datasets made from git in `storage/truenas/datasets.tsv`. Snapshots per dataset: `storage/truenas/snapshots.tsv`.

## Gaps (2026-12-18)

- **The pool is nearly full.** New owners for old datasets and merging `immich-2` into `immich-2` wait for the 40 TB pool (#497).
- **TrueNAS apps are reached over plain HTTP** from the edge Traefik (ports 30080 and 8384 on `10.10.10.5`). The lab's standard is TLS with both sides proving who they are; until the apps get certificates, the LAN path between the edge VM and TrueNAS is unencrypted.
- **Phase 4:** TrueNAS moves to a new host, pve-nas ([Roadmap](../../Roadmap.md)).
