---
tags: [area/docker, type/readme]
reviewed: 2026-12-19
---

# Music (Encore)

The live-show library as a music app: https://music.hughboi.cc. [Navidrome](https://www.navidrome.org/) reads and streams the files; `web/` is our own player in front of it, plain JavaScript with no build step. Runs on dock-prod, behind the Pocket ID sign-in.

## Use it

- **Browse:** artists, shows by year, each show with its sets and cover; "on this day"; search by song, venue, city or date.
- **Gapless:** one song runs into the next with nothing between them (`web/js/mux.js` rebuilds the files into one stream in the browser; FLAC is passed on bit for bit).
- **Quality:** Settings. Lossless, or a smaller copy made as it plays, chosen separately for Wi-Fi and mobile data; it steps down by itself when the connection cannot keep up.
- **Phone:** open it and Add to Home Screen. **TV:** the arrow keys of a remote move between things. **Keys:** listed under Settings.
- **AirPlay and old devices:** Settings, Compatible playback (a short gap between songs).

## How it fits together

| Part | What it does |
|---|---|
| `navidrome` | Scans the two concert folders (read-only) every night at 07:00 and at start, streams and transcodes. No way out of its own network |
| `music` | nginx: serves `web/`, passes `/rest` to Navidrome and two read-only questions (`/extra`) to the show archive on dock-prod for sets, the checked mark and the video link. The player works without the archive, just without those |
| `navidrome-data` | Runs once before Navidrome: gives the data folder to its user |

- **Sign-in:** Pocket ID at Traefik. nginx then tells Navidrome the listener is `listener`, whatever a request says, so there is no second password. Navidrome believes that header from the player's address only. Account management is refused at nginx.
- **Data:** `/home/hughboi/data/navidrome` on dock-prod (accounts, playlists, favourites, play counts), in the VM's nightly backup. The library itself can be rebuilt by scanning.
- **Nothing leaves the house:** usage reports, artist lookups, scrobbling to other services and sharing are off (`docs/5-security/Telemetry.md`).
- **Moving to Talos (2026-12-20):** `apps/kubernetes/talos/apps/music` is the next home; this copy runs until the cutover there.
- **Deploy:** on merge (`apps/docker/deploy-targets.txt`, no secrets).
- **Updates:** images are pinned; Renovate opens the PRs.

## Check it works

- `docker ps` on dock-prod: `music` is healthy (that check also creates the account on first start).
- A first scan of the whole library over NFS takes a while; shows appear as it goes. `docker logs navidrome` shows it.

## Artist pictures

An artist's picture is the `folder.jpg` (or `folder.png`, `poster.jpg`) in their folder on the shares, served through the nugs app. Where there is none the player shows the initial; to give an artist a picture, put a `folder.jpg` there.

## Try it on your own machine

Needs Docker, Node and Chrome, and a folder of FLAC files laid out as `<artist>/FLAC/<yyyy-mm-dd venue>/`. Make an override outside the repo that points `navidrome-data`'s `/data` at a throwaway folder, and sets `navidrome` to `user: "0:0"` with your folders mounted at `/music/TrueNAS` and `/music/Synology` and a throwaway `/data`, and publishes `127.0.0.1:18099:8080` for `music`; then `docker compose -f compose.yaml -f <override> up -d`.

- `node --test apps/docker/music/test/mux.test.mjs` checks the repackager; with `FLAC=<file.flac>` it also checks a real file, every sample.
- `node apps/docker/music/test/play.mjs` uses the player in a headless Chrome (24 checks). It needs a show with more than eight songs and one recording over 5 MB, and it makes and deletes a playlist and a favourite.
