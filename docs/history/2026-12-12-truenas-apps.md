---
tags: [area/storage, type/history]
reviewed: 2026-12-18
---

# 2026-12-12: Syncthing and FileBrowser Quantum moved from dock-prod to TrueNAS

Both ran as Docker containers on dock-prod with their data on its disk or over NFS. They moved to TrueNAS's own app runtime (`storage/truenas/apps/`, applied by `scripts/truenas-apps.sh`), next to the data they serve, as part of emptying dock-prod (Roadmap Phase 4). The steps below were each app's MANUAL until 2026-12-18; they were run once, from the Mac, on the branch that added the app's folder (its merge switched Traefik to TrueNAS), after `scripts/truenas-datasets.sh --apply` had made the `The Archive/apps/<app>` dataset.

## Syncthing

1. Stop the Docker one: `ssh dock-prod 'docker stop syncthing'`. The other devices keep their files and queue changes.
2. Copy its whole folder (config, keys, database, synced folders) into the dataset: `scripts/truenas-apps.sh copy-in syncthing dock-prod /home/hughboi/data/syncthing`. Done 2026-12-13 (1.9 GB; restic snapshot `08e5ff31` tagged `pre-truenas-move` taken first, with Syncthing stopped). If dock-prod refuses to read some files, run it again with `SRC_SUDO=1` in front.
3. Start it on TrueNAS: `scripts/truenas-apps.sh --apply syncthing`.
4. Merge the branch (Traefik: syncthing.hughboi.cc to TrueNAS). Open the UI; if it has no GUI user and password (Settings, GUI), set them: the UI port is reachable on the LAN now, not only through Traefik.
5. On each device: the server should come back "Connected" by itself (same device ID). If one has the server's address typed in as `tcp://10.10.10.10:22000`, change it to `dynamic` (or `tcp://10.10.10.5:22000`).
6. After a few days of clean syncing, take the Docker one down for good: `ssh dock-prod 'docker compose -p syncthing down'`, and delete `/home/hughboi/data/syncthing` there yourself.

## FileBrowser Quantum

1. Its secrets, from the Docker file to this folder. The Docker file is encrypted to the homelab key only, which lives on Athena, so it is decrypted there (only in the pipe, read from this branch) and encrypted again for the homelab and Mac keys (the storage/truenas rule in `.sops.yaml`): `ssh athena 'cd homelab && git fetch -q origin truenas-apps && git show FETCH_HEAD:apps/docker/_sunset/filebrowser-quantum/.env.sops | sops -d --input-type dotenv --output-type json /dev/stdin | sops --encrypt --input-type json --output-type yaml --filename-override storage/truenas/apps/filebrowser-quantum/secrets.sops.yaml /dev/stdin' > storage/truenas/apps/filebrowser-quantum/secrets.sops.yaml`, then commit it on the branch. Done 2026-12-13.
2. Stop the Docker one: `ssh dock-prod 'docker stop filebrowser-quantum'`.
3. Copy its database: `scripts/truenas-apps.sh copy-in filebrowser-quantum dock-prod /home/hughboi/data/filebrowser-quantum`.
4. Start it on TrueNAS: `scripts/truenas-apps.sh --apply filebrowser-quantum`.
5. Merge the branch (Traefik: files.hughboi.cc to TrueNAS). Sign in with Pocket ID and open both folders.
6. Semaphore: `nfs-mounts` (unmounts homelab and isos on dock-prod), then `scripts/truenas-nfs.sh --apply` (removes those two exports; the data and SMB shares stay).
7. After a few days: `ssh dock-prod 'docker compose -p filebrowser-quantum down'`, and delete `/home/hughboi/data/filebrowser-quantum` there yourself.

The last step of each (taking the Docker copy down and deleting its folder on dock-prod) was left to the owner; dock-prod goes away with Phase 4 anyway.
