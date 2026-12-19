---
tags: [area/talos, type/history]
---

# RomM moved from Docker to Talos

2026-12-08 to 2026-12-09. RomM was the first production app moved from dock-prod's Docker to the Talos cluster, following [runbook 11.7](../9-talos/11-Apps.md#117-move-an-app-from-docker). Where it lives now: [apps/kubernetes/talos/apps/romm](../../apps/kubernetes/talos/apps/romm/README.md).

## What moved where

- The ROMs went into one clean library on TrueNAS, `The Archive/Gaming`, in the ES-DE layout (`roms/<system>/`, `bios/<system>/`) so Bazzite/ES-DE can read the same folders. Sources: the Docker library (`Gaming/Romm/library`, Structure B), the old `Emulation/Roms` folder from a snapshot (it had the Switch games), later the games on the LaCie drive (`import.py`). Folder names changed to ES-DE's (`3ds` to `n3ds`; `nintendo-dsi` merged into `nds`); the empty `ps2` and `wii` placeholders went.
- Every game became one file named after its folder (`roms/gba/Pokemon - Emerald.gba`). The loose copies next to the folders were byte-identical (checked by md5) and went to `Gaming/archive/duplicates/`; the Pokemon Unbound patch kit to `archive/romhacks/`; old emulator saves (2025-04) to `archive/`. Nothing was deleted.
- Switch: one folder per game with `update/` and `dlc/` subfolders, which RomM shows as one game. Animal Crossing and Sword only had their updates; the base games are on the Steam Deck.
- Saves, states and screenshots (`assets`) and the cover cache (`resources`) were copied to `Gaming/romm/`. MariaDB and Redis are on Longhorn: a database never goes over NFS.

## The database

The Docker database was kept, not started fresh: it had 93 saves, 168 states, 104 screenshots and 6 collections tied to game ids. Because every path and name had changed, a SQL rewrite ran on the loaded dump before the first scan: `roms.fs_path`/`fs_name` (and `fs_name_no_tags`, `fs_name_no_ext`), `rom_files.file_path`/`file_name`, and `roms.full_path_hash`, which is `sha256("<fs_path>/<fs_name>")`. The platform `new-nintendo-3ds` got `fs_slug` `n3ds`, the empty leftover platforms were removed. A dry run against the live Docker database (in a transaction, rolled back) showed every row first; a rehearsal on the cluster then scanned with no duplicates and nothing missing. The cutover repeated it with a final dump. The save files needed no change: their paths are by user, platform folder and game id, all unchanged.

Two snags: the Docker database had foreign-key names containing a raw `0xFF` byte (`rom_notes\xFF1`), which MariaDB dumps but won't load, so the dump was piped through `perl -pe 's/\xff/_ibfk_/g if /^\s*CONSTRAINT /'`; and the lab database's first migration from 5.0 to 5.5.2 failed once and passed on the retry.

## TrueNAS access

The Talos nodes mount `Gaming` over their storage card (VLAN 40). It mounted but could not be opened: the dataset uses NFSv4 ACLs, and ZFS doesn't match a squashed client's group against `group@` (its owner is `immich-2`). Fixed with a `user:hughboi` Modify entry on the dataset ([storage/truenas/README.md](../../storage/truenas/README.md)); `truenas-nfs.sh` learnt to set the mapped group too.

## Cutover

Docker RomM stopped, a final dump kept at `Gaming/Romm/docker-final-2026-12-09.sql.gz`, the API keys copied from the running container into the cluster's secret. The cluster RomM ran at `romm.talos.hughboi.cc` overnight; `romm.hughboi.cc` moved to it the next day (its own Let's Encrypt certificate, a DNS record to the cluster's Traefik). On dock-prod the nightly dump, its alerts and the NFS mount were retired; the containers' volumes are kept for a while.
