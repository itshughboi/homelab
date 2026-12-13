# Pinchflat by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Open https://pinchflat.hughboi.cc
2. Create two **Media Profiles** before adding any source. A profile's output path cannot be cleanly changed once media has downloaded.
   - **Audio**: Preferred Resolution `Audio Only` (m4a), embed thumbnail on, everything else off. Output path: `/audio/{{ source_custom_name }}/{{ upload_yyyy_mm_dd }} - {{ title }}.{{ ext }}`
   - **Video**: start from the `Media Center` preset (NFO files and artwork for Jellyfin), output under `/video/`
3. Add **Sources** (a channel or a playlist) and assign each one a profile.
4. Point a Jellyfin library at `yt-archive/pinchflat/video` only. Audio is browsed directly on the share.

## Moving the downloads to TrueNAS (once, 2026-12)

Until 2026-12-12 `/mnt/truenas/yt-archive` was a plain folder on dock-prod's disk. After the branch that made it a share is merged, from the Mac in the repo (on `main`, pulled):

1. `scripts/truenas-datasets.sh --apply` (creates `The Archive/YT-Archive`), then `scripts/truenas-datasets.sh keys` and commit the key file it writes.
2. `scripts/truenas-nfs.sh --apply` (the `YT-Archive` share, dock-prod only).
3. On dock-prod: `docker stop pinchflat`, then move the local folder out of the way: `sudo mv /mnt/truenas/yt-archive /home/hughboi/yt-archive.local` (the playbook mounts over an empty folder, and a non-mount under `/mnt/truenas` is reported).
4. Semaphore: run the `nfs-mounts` template (creates the folder and mounts the share).
5. On dock-prod: `rsync -rt --info=progress2 /home/hughboi/yt-archive.local/ /mnt/truenas/yt-archive/` (`-rt`, no owners: the share maps every client to hughboi), then `docker start pinchflat`.
6. Check a new download lands on the NAS (`ls /mnt/truenas/yt-archive/pinchflat`), then delete `/home/hughboi/yt-archive.local` yourself.
