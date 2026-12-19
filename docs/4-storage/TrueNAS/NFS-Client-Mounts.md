---
tags: [area/storage, type/reference]
reviewed: 2026-12-18
---

# NFS mounts on dock-prod

How dock-prod (`10.10.10.10`) mounts the TrueNAS shares. Every Docker app that bind-mounts `/mnt/truenas/*` depends on these being mounted with the right options: wrong ones, and an app can silently read and write an empty local folder instead of the share. The other NFS clients (the Talos nodes, the torrent VM): [TrueNAS](README.md#who-mounts-what).

## Where it is defined

The NFS lines in dock-prod's `/etc/fstab` are written from one list, `ansible/playbooks/docker/nfs-mounts/mounts.yaml`, by the playbook next to it ([its README](../../../ansible/playbooks/docker/nfs-mounts/README.md)), as a marked block. Nobody edits fstab on the host. Each run also reports what doesn't match: listed but not mounted, mounted but not listed, folders under `/mnt/truenas` that aren't mounts, and mounts no service uses. The Synology SMB share `/mnt/jellyfin` is separate (`ansible/playbooks/docker/synology-mount`).

Which mounts exist today: read `mounts.yaml` (each entry says which apps use it). On 2026-12-18 they were `immich`, `immich-2`, `restic`, `jellyfin`, `yt-audios`, `yt-archive` and `immich-2-archiver`, all from `10.10.10.5`.

## The rule: `_netdev,nofail,hard` on every data mount

| Option | Why |
|---|---|
| `_netdev` | Wait for the network before mounting at boot. Without it, a boot race leaves the share unmounted and the mount point an empty local folder |
| `nofail` | Boot carries on if TrueNAS is unreachable, instead of an emergency shell; the mount comes up later. It is a boot-time flag, so it doesn't show in `mount` output: read fstab to check it |
| `hard` | On a timeout, block and retry instead of returning an I/O error mid-write (`soft` can leave partial files) |
| `vers=3` | Only on `jellyfin`, which needs NFSv3 |

Bare `defaults` is what lost the restic repository in July 2026: the share was not mounted, restic wrote into the empty local folder, and a redeploy started a fresh repository there ([the story](../../incidents/2026-07-17-restic-repo-lost.md)).

## Add a mount

1. Allow dock-prod on the share: its line in `storage/truenas/nfs-shares.tsv`, then `scripts/truenas-nfs.sh` and `--apply`.
2. Add an entry to `ansible/playbooks/docker/nfs-mounts/mounts.yaml`, merge.
3. Run the playbook (Semaphore template `nfs-mounts`, or from `ansible/`):

```sh
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod --check --diff
```

```sh
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod
```

Changing options that conflict (`soft` to `hard`) needs an unmount and mount, not a remount: `sudo umount /mnt/truenas/<name> && sudo mount /mnt/truenas/<name>`.

## Check

Every NFS mount point is really mounted (a local filesystem type means it is not):

```sh
for p in /mnt/truenas/*; do printf '%-28s %s\n' "$p" "$(mountpoint -q "$p" && stat -f -c %T "$p" || echo NOT-MOUNTED)"; done
```

Always on: the playbook installs `nfs-mount-check`, a one-minute timer that writes `nfs_mount_up` per mount, and the central Prometheus alerts `NfsMountMissing` when one is 0. By hand: the `nfs-health` playbook (`ansible/playbooks/ubuntu/nfs-health/`) tests that each NFS line in fstab is mounted and writable and posts to ntfy when one fails; with `-e remount=true` it also mounts stale ones again. Both check that the shares are mounted, not their options: the options are this page's rule.

## Open

- dock-prod's storage card is on VLAN 10 in Proxmox (`tag=10`, found 2026-12-07; `opentofu/vms/imported.tf` keeps it as it runs), so it mounts over `10.10.10.5` at MTU 1500. Moving the mounts to `10.10.40.5` needs that card on VLAN 40 first (#5). Phase 4 retires dock-prod, and its mounts go with the apps that move.
