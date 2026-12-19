---
tags: [area/ansible, type/readme]
---

# NFS mounts from git

The NFS mounts of the Docker hosts are one list, `mounts.yaml`. This playbook writes them into `/etc/fstab` as a marked block, mounts what is missing, and reports anything that doesn't match. Nobody edits fstab on the host by hand.

## Run

Semaphore template `nfs-mounts` (pick the host), or from Athena:

```bash
cd ~/homelab/ansible
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod --check --diff   # what would change
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod                  # apply
```

The first run "adopts" the host: the hand-written lines are replaced by the managed block (same folders, same options, so nothing is remounted) and old commented-out lines are removed. A backup of the previous fstab is kept next to it (`/etc/fstab.<number>.<date>~`).

## One entry

```yaml
- {name: restic, share: Restic, opts: "defaults,_netdev,nofail,hard", used_by: [restic]}
```

| Field | Meaning |
|---|---|
| `name` | Folder under `/mnt/truenas` on the host. |
| `share` | Path under the TrueNAS pool (`nfs_pool`); spaces are fine, the playbook escapes them. |
| `opts` | Mount options, as they go into fstab. Keep `_netdev,nofail` so a missing NAS can't block the boot. |
| `used_by` | The services in `apps/docker` that bind this folder. Empty = nothing uses it; the report says so. |
| `state: absent` | Optional. Unmounts the folder and drops it from fstab. Fails if something still has files open there, which is the point. |

## Common jobs

- **Add a mount:** add the share's NFS permission for the host in TrueNAS, add an entry, merge, run.
- **Retire a mount:** add `state: absent`, merge, run. The folder goes too if only empty folders are left in it. Remove the entry in a later change.
- **Change options:** edit `opts`, merge, run. A mount in use is not remounted; the report shows "applies after a remount" until the next reboot or a manual `umount` + `mount`.

## The report

Every run ends with one line per mount and fails when it finds one of these:

| Line | Meaning |
|---|---|
| `MISSING` | In the list, not mounted (NAS down, permission missing on the share). |
| `UNMANAGED` | A network mount on the host that is not in the list: someone mounted it by hand. |
| `LOCAL` | A folder under `/mnt/truenas` that is not a mount. A container writing there fills the host's own disk while looking like it writes to the NAS. If it is deliberate, add it to `nfs_local_ok`. |

`NOT USED by any service` on an `ok` line is information, not a failure.

## The watch

The playbook installs `nfs-mount-check` with a one-minute timer on every host that has mounts. It writes `nfs_mount_up` for each mount in the managed fstab block (1 when mounted and answering within 10 seconds, 0 when not), and the central Prometheus alerts on 0 after 5 minutes (`NfsMountMissing`, critical) and when the check itself stops reporting (`NfsMountCheckStale`). It also writes the free space and size each share reports (`nfs_mount_avail_bytes`, `nfs_mount_size_bytes`). The TrueNAS datasets have no quotas, so that free space is the pool's, and it is what `TrueNASPoolSpaceLow` (under 150 GB) and `TrueNASPoolSpaceCritical` (under 50 GB) read, because TrueNAS itself does not export it. A new mount is watched as soon as the playbook has run; there is no second list to keep.

## Not here

The Synology SMB share (`/mnt/jellyfin`) stays in `playbooks/docker/synology-mount`, because it needs a credentials file.
