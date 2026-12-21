---
tags: [area/talos, type/runbook]
reviewed: 2026-12-20
---

# Music on Talos: copy the data, cut over

The app is deployed by Argo CD when its branch is merged. These steps are the ones that are not git: one data copy, then the switch. Nothing here deletes anything on dock-prod; the Docker copy keeps running until the name moves, so going back is one DNS change.

## 0. Before the merge (the owner runs these)

1. Allow the Talos nodes on the TrueNAS share: `scripts/truenas-nfs.sh` without `--apply` to read the plan (the `Jellyfin` line gains the six node addresses), then with `--apply`.
2. Edge: merged routes are live once the edge's checkout has pulled. The Semaphore template `nugs-api-lan` (run once, `--limit dock-prod`) makes nugs-api answer on `10.10.10.10:8765`.

## 1. Check the new copy beside the old

1. After the merge: `kubectl --context admin@talos-minipc -n music get pods` shows `music` 2/2 ready (the first scan runs in the background).
2. `curl -sS -o /dev/null -w '%{http_code}\n' --resolve music.hughboi.cc:443:10.10.30.71 https://music.hughboi.cc/manifest.webmanifest` answers 200.
3. In a browser with a hosts entry for `music.hughboi.cc` pointing at `10.10.30.71`, sign in and play a show. It starts with an empty library of accounts and play counts: the copy in step 2 of the cutover brings those.

## 2. Cutover

1. Stop the Docker Navidrome so the data is quiet: on dock-prod `docker stop navidrome music`.
2. Copy its data into the new volume (about the size of its folder, `du -sh /home/hughboi/data/navidrome`): scale the Talos copy down (`kubectl -n music scale deploy/music --replicas=0`), run a throwaway pod that mounts `music-data` and `kubectl cp` or `tar` the folder in (skip `cache/`), `chown -R 1000:1000` it, then scale back up to 1.
3. A branch that adds `music	300	A	10.10.30.71` to `network/dns/hughboi.cc.tsv` (the player's name then bypasses the edge and dock-prod), with the Docker `apps/docker/music` moved to `apps/docker/_sunset/` and its row in `deploy-targets.txt` removed.
4. Check: sign in, play a show, and look at a show's sets (that is the `/extra` call to the archive).

Going back: remove the DNS line, `docker start navidrome music` on dock-prod.
