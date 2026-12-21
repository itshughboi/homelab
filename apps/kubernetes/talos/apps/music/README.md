---
tags: [area/talos, type/readme]
reviewed: 2026-12-20
---

# Music (Encore) on Talos

The live-show library as a music app: https://music.hughboi.cc. What it does and how to use it: [the Docker copy's README](../../../../docker/music/README.md) (same player, same Navidrome). This folder is the Talos version, built 2026-12-20 so that music can leave dock-prod. **Until the cutover in [MANUAL.md](MANUAL.md), the name still goes to the Docker copy on dock-prod** and this one is only reachable by `--resolve`.

| | |
|---|---|
| Sign-in | Pocket ID (`sso-middleware.yaml`); one path (`/manifest.webmanifest`) is open for the Homepage tile's check |
| Pod | `music.yaml`: Navidrome (listens on 127.0.0.1 only) and nginx with our player (`web/`, a copy of the Docker one until that is retired) in one pod; nothing but nginx can reach Navidrome |
| Library | TrueNAS share `The Archive/Jellyfin`, folder `Concerts`, read-only, over the storage NICs (`storage.yaml`); mounted at `/music/TrueNAS`, the path the Docker copy used, so a copied database still finds its files. Only TrueNAS for now: the Synology copy is not mounted |
| Data | Longhorn `music-data` (accounts, playlists, favourites, play counts): in the nightly Longhorn backups |
| Show archive | `/extra` goes to `https://nugs-api.hughboi.cc` (the edge's route `nugs-api`: Talos nodes only, GET, three paths). Where the archive runs is that route's target, not this app's concern |
| Secrets | none |

- Change the player: edit `web/` and `nginx.conf`, merge; the ConfigMaps change name with their content, so the pod restarts by itself. A new file in `web/` must also be listed in `kustomization.yaml`.
- A scan of the library runs at 07:00 every night and at first start; the first one over NFS takes a while.
- Navidrome reads the library read-only and `ND_SCANNER_PURGEMISSING=never` keeps playlists when a share is away.
- Nothing leaves the house: usage reports, lookups, scrobbling and sharing are off (`docs/5-security/Telemetry.md`).
