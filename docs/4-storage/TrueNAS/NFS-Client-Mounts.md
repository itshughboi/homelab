# NFS Client Mounts (dock-prod → TrueNAS)

Canonical reference for how **dock-prod** (`10.10.10.10`) mounts the TrueNAS shares
(`10.10.10.5`, pool "The Archive"). All app bind-mounts that point at `/mnt/truenas/*`
depend on these being mounted with the **right options** — get the options wrong and an
app can silently read/write an empty *local* directory instead of the share.

Since 2026-11-14 the NFS lines in dock-prod's fstab are generated from one list in git, `ansible/playbooks/docker/nfs-mounts/mounts.yaml`, by the playbook next to it ([its README](../../../ansible/playbooks/docker/nfs-mounts/README.md)). Nobody edits fstab on the host by hand.

## The rule: never use bare `defaults`

Every NFS line in `/etc/fstab` **must** carry `_netdev,nofail,hard` (in addition to
`defaults`). Bare `defaults` caused the 2026-07-17 restic data-loss incident
([#44](https://gitea.hughboi.cc/hughboi/homelab/issues/44)): on a boot race (mount tried
before the network was up) or a transient NFS drop, the share stayed unmounted, so
`/mnt/truenas/restic` was just an empty directory on dock-prod's root disk — restic
backed up into it and, on redeploy, re-initialized a fresh repo over the empty path,
destroying the history. Nothing was ever deleted on TrueNAS.

| Option | Why |
| --- | --- |
| `_netdev` | Treat as a network device: wait for the network before mounting at boot, and unmount before the network goes down. Prevents the boot-race empty-dir trap. |
| `nofail` | Don't block/abort boot if TrueNAS is unreachable. The mount comes up later (with `_netdev`) instead of dropping you to an emergency shell. |
| `hard` | On an NFS timeout, **block and retry** rather than return an I/O error. `soft` can return errors mid-write → silent corruption/partial data. Always prefer `hard` for data mounts. |
| `bg` | (was on the eros mount; no mount in the list uses it today) Retry the mount in the background if the first attempt fails, so boot isn't held up. |
| `vers=3` | (jellyfin) Pin NFSv3 where the client/app needs it. Keep it — just append the safety flags. |

> `nofail` is a boot-time flag and does **not** appear in the runtime `mount` output —
> that's expected. Verify it by reading `/etc/fstab`, not `mount`.

## Current fstab (dock-prod `/etc/fstab`)

What the playbook writes from `mounts.yaml` today (the two read-only mounts for Filebrowser are the exception to the rule above: they carry `ro,_netdev,nofail` without `hard`):

```
10.10.10.5:/mnt/The\040Archive/Epoch-2/Pictures /mnt/truenas/immich     nfs defaults,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/Liyah            /mnt/truenas/liyah      nfs defaults,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/Restic           /mnt/truenas/restic     nfs defaults,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/Jellyfin         /mnt/truenas/jellyfin   nfs defaults,vers=3,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/YT-Audios        /mnt/truenas/yt-audios  nfs defaults,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/Gaming/Romm      /mnt/truenas/romm       nfs defaults,_netdev,nofail,hard 0 0
10.10.10.5:/mnt/The\040Archive/Homelab          /mnt/truenas/homelab    nfs ro,vers=4.2,_netdev,nofail 0 0
10.10.10.5:/mnt/The\040Archive/ISOs             /mnt/truenas/isos       nfs ro,vers=4.2,_netdev,nofail 0 0
```

(Spaces in the TrueNAS dataset path are escaped as `\040` in fstab; the playbook does that. The older mounts `paperless`, `immich2`, `music` and `eros` are not in the list any more.)

## Adding a new mount

Allow dock-prod on the share in TrueNAS, add an entry to `ansible/playbooks/docker/nfs-mounts/mounts.yaml`, merge, and run the playbook:

```sh
cd ansible
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod --check --diff   # what would change
ansible-playbook playbooks/docker/nfs-mounts/main.yaml -l dock-prod                  # apply
```

Changing `soft`→`hard` (or otherwise changing conflicting options) needs a full cycle,
not a remount: `sudo umount /mnt/truenas/<name> && sudo mount /mnt/truenas/<name>`.

## Verifying / catching regressions

```sh
# Is every NFS share actually mounted (not an empty local dir)?  ext2/3 fstype = NOT mounted.
for p in /mnt/truenas/*; do printf '%-28s %s\n' "$p" "$(mountpoint -q "$p" && stat -f -c %T "$p" || echo NOT-MOUNTED)"; done
```

The `nfs-health` Ansible playbook (`ansible/playbooks/ubuntu/nfs-health/`) checks that
each fstab NFS entry is mounted + writable and re-mounts stale ones, alerting to ntfy
`homelab` on failure. It verifies *mounted*, not *options* — this doc is the source of
truth for the options.

## Known issue: `paperless` export access-denied

As of 2026-08-12, `/mnt/truenas/paperless`
(`10.10.10.5:/mnt/The Archive/Epoch-1/Legacy/Documents/Financial`) fails to mount with
`access denied by server` — dock-prod is not permitted by that dataset's NFS export, so
paperless has been running off a **local** directory at the mountpoint, not the share.
The fstab options are correct; the fix is on the **TrueNAS side** (add dock-prod
`10.10.10.10` to the Financial dataset's NFS share allow-list, or correct the export
path), then `sudo mount /mnt/truenas/paperless` and confirm `fstype=nfs`.

The `paperless` mount is not in `mounts.yaml` today, so nothing on dock-prod mounts this export any more; to bring it back, fix the export first and then add an entry.
