# Jellyfin

**URL:** https://jellyfin.hughboi.cc
**Docs:** https://jellyfin.org/docs/

Self-hosted media server. Streams Films, TV Shows, Music, and Concerts from the TrueNAS NFS mount, plus a concert collection on the Synology (SMB). No subscription, no tracking, no telemetry.

## Stack

Two containers: `jellyfin`, which runs as `1000:1000` (hughboi), and `jellyfin-exporter`, a small home-built Prometheus exporter (`./jellyfin-exporter`, built on dock-prod) that polls Jellyfin's API with `JELLYFIN_API_KEY` from `.env.sops`.

## Network Layout

- `proxy` network — Traefik handles external access; the exporter is also on `promgraftail`, where Prometheus scrapes it
- No database container — Jellyfin uses its own internal SQLite database stored in `/config`

## Volumes

| Host Path | Container Path | Purpose |
|---|---|---|
| `/home/hughboi/data/jellyfin/config` | `/config` | Jellyfin config, DB, metadata, thumbnails |
| `/home/hughboi/data/jellyfin/cache` | `/cache` | Transcoding cache |
| `/mnt/truenas/jellyfin/Films` | `/Films:ro` | Film library |
| `/mnt/truenas/jellyfin/TVShows` | `/TVShows:ro` | TV library |
| `/mnt/truenas/jellyfin/Music` | `/Music:ro` | Music library |
| `/mnt/truenas/jellyfin/Concerts` | `/Concerts:ro` | Concert videos |
| `/mnt/jellyfin/Concerts` | `/synology/Concerts` (read-only) | Concert collection on the Synology (SMB mount, `ansible/playbooks/docker/synology-mount/`). If the share is not mounted the container does not start |

All media mounts are `:ro` — Jellyfin never writes to the media directories.

## GPU Transcoding

GPU hardware transcoding (Intel Arc A380) is enabled in compose: the container gets `/dev/dri/card0`, `/dev/dri/card1` and `/dev/dri/renderD128`, and joins the host's `render` (`993`) and `video` (`44`) groups. In Jellyfin:

1. The `devices` section in compose:
```yaml
devices:
  - /dev/dri/card0:/dev/dri/card0
  - /dev/dri/card1:/dev/dri/card1
  - /dev/dri/renderD128:/dev/dri/renderD128
```
2. In Jellyfin UI → Dashboard → Playback → Transcoding, select the hardware acceleration type (VA-API for Intel/AMD)
3. Set the VA-API device to `/dev/dri/renderD128`
4. Restart the container

## NFS Mount Setup

The TrueNAS share `Jellyfin` is one NFS mount at `/mnt/truenas/jellyfin` (NFS v3). `/etc/fstab` on dock-prod is generated from `ansible/playbooks/docker/nfs-mounts/mounts.yaml`: change the mount there, merge, and run the `nfs-mounts` playbook, not by editing fstab by hand.

## First Run

1. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod (it also builds the exporter image)
2. Navigate to https://jellyfin.hughboi.cc
3. Complete the setup wizard — add libraries pointing to `/Films`, `/TVShows`, `/Music`, `/Concerts`
4. Let the initial scan complete (can take a while for large libraries)

## Upgrade Notes

- Config and DB are in `/home/hughboi/data/jellyfin/config` (in the restic backup of `/home/hughboi`). Take an extra copy before major version upgrades.
- Jellyfin does not have automatic DB migrations between all major versions — always check the [upgrade notes](https://jellyfin.org/docs/general/administration/upgrading/) first.
- The cache in `/home/hughboi/data/jellyfin/cache` can be safely deleted between upgrades — it will be rebuilt.

## Troubleshooting

**Media not appearing after adding library:**
- Trigger a manual library scan: Dashboard → Libraries → click the refresh icon
- Check that the NFS mounts are present on the host: `ls /mnt/truenas/jellyfin/`

**Transcoding errors / playback stutters:**
- If hardware acceleration is not selected in the Jellyfin UI, Jellyfin uses CPU for on-the-fly transcoding. High-bitrate 4K streams will be heavy. Select it (see GPU Transcoding) or reduce the client's max streaming bitrate.

**Permission denied on config directory:**
- `sudo chown -R 1000:1000 /home/hughboi/data/jellyfin/config`
