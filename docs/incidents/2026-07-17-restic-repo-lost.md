---
tags: [area/backups, type/incident]
reviewed: 2026-12-18
---

# 2026-07-17: the restic repository came up empty

Moved from `apps/docker/restic/README.md`. The rule that came out of it (NFS mounts with `_netdev,nofail,hard`) is in that README.

2026-07-17: the repository at `/mnt/truenas/restic` was found completely empty despite container logs showing a successful 96GiB backup as recently as two days prior — no ZFS snapshots existed to recover the lost history from. Real source data (`/home/hughboi`) was independently verified intact throughout; only the backup archive itself was lost. A fresh full backup was taken and confirmed successful.

**Root cause (identified 2026-08-12):** the fstab entry for this mount used bare `defaults` (no `_netdev` / `nofail`) — unlike the immich mounts which correctly had `_netdev`. When the NFS share was not mounted at container start (boot race before networking, or a transient NFS drop), `/mnt/truenas/restic` was just an **empty local directory** on dock-prod's root filesystem, so restic saw an empty repo (and left a local `tmp-for-restore/`). The real repo on TrueNAS was never deleted — there was nothing to recover with a ZFS snapshot because nothing was deleted; the old history was only lost once the empty local path got re-initialized as a new repo on redeploy. This also explains the `exit 128` and the `RestartCount: 0` (restart loop hit the same broken state). **Fix:** the fstab entry now uses `defaults,_netdev,nofail,hard` (see below) and was remounted. Verified 2026-08-12: 21 healthy snapshots, `restic-check` passing daily, `restic-prune` running daily.

See [Gitea issue #44](https://gitea.hughboi.cc/hughboi/homelab/issues/44) for the full writeup.
