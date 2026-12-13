# Pinchflat

**URL:** https://pinchflat.hughboi.cc
**Docs:** https://github.com/kieraneglin/pinchflat/wiki

YouTube downloader built on yt-dlp. Watches channels and playlists and drops plain files on the NAS (`/mnt/truenas/yt-archive`, the TrueNAS dataset `YT-Archive`); it is not a player. Replaces Tube Archivist for most content: audio is played straight from the NAS share, and only real videos go to Jellyfin.

By hand (first run, a fresh install): [MANUAL.md](MANUAL.md).

## Stack

Single container, SQLite database. No secrets, so it deploys in `plain` mode.

Pinchflat has **no login of its own**. Keep it reachable from the LAN only, or set `BASIC_AUTH_USERNAME` / `BASIC_AUTH_PASSWORD` (which would mean moving this service to `sops` mode).

## Volumes

| Host Path | Container Path | Purpose |
|---|---|---|
| `/home/hughboi/data/pinchflat/config` | `/config` | SQLite database and settings. Local disk on purpose: SQLite misbehaves on NFS |
| `/mnt/truenas/yt-archive/pinchflat` | `/downloads` | Downloaded media, on TrueNAS: dataset `The Archive/YT-Archive` (`storage/truenas/datasets.tsv`), NFS share for dock-prod only (`nfs-shares.tsv`), mounted by the `nfs-mounts` playbook. When the share is not mounted Pinchflat does not start (`create_host_path: false`) rather than write to dock-prod's disk, and the mount check alerts (`NfsMountMissing`) |

## Choosing what downloads

Pinchflat downloads everything new from a source. To narrow it:

- Use a playlist of your own as the source and add videos to it from YouTube
- Title Filter Regex on the source (advanced mode)
- Download Cutoff Date on the source, to skip a channel's back catalogue

## Upgrade Notes

- Back up `/home/hughboi/data/pinchflat/config` before bumping the image tag.
- Pinchflat updates its bundled yt-dlp daily on its own, so the image tag matters less than usual.
- The image runs on `:latest` because upstream never pushed a `v2025.9.26` image tag (pulling it fails with `manifest unknown`); the newest version tag is `v2025.6.6`, which predates the Deno fix.
- Upstream releases have slowed (last: v2025.9.26). There is a community-maintained fork at https://github.com/CommunityMaintained/pinchflat if upstream stalls.

## Troubleshooting

**Downloads fail with permission errors:**
- The container runs as root by default. If the NFS export squashes root, add `user: "1000:1000"` to the service and `chown` the config directory to match.

**Nothing downloads after adding a source:**
- The first index of a large channel is slow, and indexing jobs are staggered. Check the source page and `docker logs pinchflat`.
