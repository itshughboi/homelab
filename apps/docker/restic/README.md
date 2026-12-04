# Restic

**Docs:** https://restic.readthedocs.io/

File-level backup to TrueNAS NFS. Restic creates deduplicated, encrypted snapshots of `/home/hughboi` and sends them to the restic repository on TrueNAS. No web UI — managed via CLI or by checking container logs.

## Three-Container Design

| Container | Role | Schedule |
|---|---|---|
| `restic` (backup) | Creates new snapshots | Every 12 hours + on startup |
| `restic-prune` | Removes old snapshots per retention policy | Daily at 04:00 |
| `restic-check` | Verifies repository integrity (10% data read) | Daily at 05:15 |

All three containers use the same `mazzolino/restic` image. The role is determined by which env vars are set (`BACKUP_CRON`, `PRUNE_CRON`, or `CHECK_CRON`).

## Repository

The restic repository lives at `/mnt/truenas/restic` on the host (NFS mount). All three containers mount this as `/restic`.

## Backup Source

`/home/hughboi` is backed up recursively, minus the paths in [`excludes.txt`](excludes.txt). The
backup is tagged `restic-proxmox` for identification.

restic is for **Docker app data, configs, database dumps and the permanent archive**
(`~/archive`). Media and things that rebuild themselves stay out.

### What's excluded (decided 2026-10-25)

| Excluded | Size then | Why |
|---|---|---|
| `nugs_downloader/` | 36.5 GB | Downloaded concerts (`tmp_downloads/`, 35 GB) and download logs (1.5 GB). Concerts can be downloaded again and are headed for Jellyfin on TrueNAS. The scripts live in the Gitea repo `hughboi/nugs_downloader`: **push script changes there**, restic no longer copies them |
| Video/audio files directly in `~` (`*.mp4`, `*.mkv`, `*.mov`, `*.m4v`, `*.avi`, `*.webm`, `*.ts`, `*.flac`, `*.mp3`) | 11.4 GB | `broken_restream_48183.mp4` (unplayable) and `broken_restream_48183_fixed.mp4` (3 h 1080p livestream recording). Media belongs on TrueNAS. Only the top level: Immich's videos under `data/immich/upload/` are still backed up |
| `.vscode-server/`, `.cache/` | 7.4 GB | VS Code remote reinstalls itself on connect; caches rebuild |

Still backed up on purpose: the raw database folders of grimmory (`data/grimmory/config`),
ezbookkeeping (`homelab/apps/docker/ezbookkeeping/mysql-data`) and UniFi (`data/unifi/db`), next to
their dumps in `backups/dumps`. **Restore from the dumps**: a database folder copied while the
database runs is not guaranteed to be consistent. The raw copy is a small (~0.9 GB) second chance.

Retired apps' data is not excluded, it is **moved to the permanent archive** first: on 2026-10-25
`data/uptime_kuma`, `data/soularr`, `data/crowdsec` and `data/vaultwarden/data_corrupted_2026-04-23`
became tarballs in `~/archive/sunset/<app>/` (with compose file and README.txt), which restic keeps.

After this the backup went from 69.8 GiB to about 15 GiB.

## Retention Policy (`RESTIC_FORGET_ARGS`)

Nothing may be lost by accident (docs/Backup-Recovery.md, "Data retention"): recent history plus
**one snapshot per year, forever**.

| Policy | Value |
|---|---|
| `--keep-last` | 14 snapshots (7 days at two runs a day) |
| `--keep-daily` | 14 days |
| `--keep-weekly` | 8 weeks |
| `--keep-monthly` | 24 months |
| `--keep-yearly` | `unlimited` (needs restic 0.17+; the image ships 0.18.1) |

The `restic` container runs `forget` after each backup; `restic-prune` then frees the space daily.

## Key Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

| Variable | Purpose |
|---|---|
| `RESTIC_PASSWORD` | Encryption password for the repository — **never lose this** |
| `TZ` | Timezone for cron scheduling (`America/Denver`) |

## Incident History

2026-07-17: the repository at `/mnt/truenas/restic` was found completely empty despite container
logs showing a successful 96GiB backup as recently as two days prior — no ZFS snapshots existed
to recover the lost history from. Real source data (`/home/hughboi`) was independently verified
intact throughout; only the backup archive itself was lost. A fresh full backup was taken and
confirmed successful.

**Root cause (identified 2026-08-12):** the fstab entry for this mount used bare `defaults`
(no `_netdev` / `nofail`) — unlike the immich mounts which correctly had `_netdev`. When the NFS
share was not mounted at container start (boot race before networking, or a transient NFS drop),
`/mnt/truenas/restic` was just an **empty local directory** on dock-prod's root filesystem, so
restic saw an empty repo (and left a local `tmp-for-restore/`). The real repo on TrueNAS was
never deleted — there was nothing to recover with a ZFS snapshot because nothing was deleted; the
old history was only lost once the empty local path got re-initialized as a new repo on redeploy.
This also explains the `exit 128` and the `RestartCount: 0` (restart loop hit the same broken
state). **Fix:** the fstab entry now uses `defaults,_netdev,nofail,hard` (see below) and was
remounted. Verified 2026-08-12: 21 healthy snapshots, `restic-check` passing daily,
`restic-prune` running daily.

See [Gitea issue #44](https://gitea.hughboi.cc/hughboi/homelab/issues/44) for the full writeup.

## Checking Backup Status

```sh
# List snapshots
docker exec -it restic restic snapshots

# See what's in the latest snapshot
docker exec -it restic restic ls latest

# Check repo integrity manually
docker exec -it restic-check restic check --read-data-subset=10%
```

## Restoring Files

```sh
# List snapshots to find the one to restore from
docker exec -it restic restic snapshots

# Restore a specific file from a snapshot
docker exec -it restic restic restore SNAPSHOT_ID \
  --target /tmp-for-restore \
  --include /mnt/volumes/data/specific/file.txt

# Restore everything from a snapshot
docker exec -it restic restic restore latest --target /tmp-for-restore
```

The `/tmp-for-restore` path inside the container maps to `/mnt/truenas/restic/tmp-for-restore` on the host (from the backup container's volume mount).

## Compression

`RESTIC_COMPRESSION=auto` — Restic auto-selects the best compression level. This was added in Restic 0.14+.

## Upgrade Notes

- The restic repository format is versioned. After upgrading the restic binary, run:
```sh
docker exec -it restic restic migrate
```
- The repository password (`RESTIC_PASSWORD`) must be stored separately from the repository. If lost, the repository is permanently inaccessible.

---

## TrueNAS NFS Mount

> Since 2026-11-14 `/etc/fstab` on dock-prod is generated from `ansible/playbooks/docker/nfs-mounts/mounts.yaml` (entry `restic`, same options as below). Change the mount there, not by hand; the steps below are how it was first set up and why the options matter.

1. On Ubuntu host, add the mount (make sure /mnt/truenas/restic exists prior)
```sh
sudo mount "truenas:/mnt/The Archive/Restic" /mnt/truenas/restic
```
2. Mount upon reboot ``` nano /etc/fstab ```
```sh
# Use _netdev,nofail,hard — NOT bare `defaults`. Bare defaults caused the 2026-07-17
# data-loss incident: on a boot race / NFS drop the share silently stayed unmounted and
# restic backed up into (and re-init'd) an empty local dir. See Incident History above.
#   _netdev : wait for the network before mounting (and unmount before network down)
#   nofail  : don't hang boot if TrueNAS is unreachable
#   hard    : block (rather than error out) on an NFS timeout, so restic never sees a
#             half-there mount as "empty"
10.10.10.5:/mnt/The\040Archive/Restic /mnt/truenas/restic nfs defaults,_netdev,nofail,hard 0 0
```

## TrueNAS Permissions
1. Click on the Dataset -> Edit Permissions <br>
User: hughboi (Apply user CHECKED) <br>
Group: hughboi (Apply Group CHECKED) <br>

***
**Advanced**: <br>
Apply permissions recursively (CHECKED) <br>
Apply permissions to child datasets (CHECKED) <br>

***
**Access**:
- User: RWX
- Group: RX
- Other: RX
