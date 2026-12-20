---
tags: [area/talos, type/readme]
---

# romm

RomM at `https://romm.hughboi.cc`. Moved from Docker on 2026-12-09: [history](../../../../../docs/history/2026-12-09-romm-to-talos.md); the old Docker files are in `apps/docker/_sunset/romm/`.

## Where things live

| What | Where |
|---|---|
| ROMs, BIOS | TrueNAS `The Archive/Gaming/roms/<system>/` and `bios/<system>/`: the ES-DE layout, one file per game, so Bazzite/ES-DE can read the same folders. `config.yaml` tells RomM the layout |
| Saves, save states, screenshots | `Gaming/romm/assets/`. RomM is the sync hub: its clients (Argosy, Grout, decky-romm-sync, RetroArch tools) pull and push saves through it |
| Metadata cache (covers it fetched) | `Gaming/romm/resources/` |
| Database, Redis | Longhorn (`pvc.yaml`): a database never goes over NFS. In Longhorn's nightly backup like every volume |
| Database backup | `romm-db-backup` CronJob, nightly to `Gaming/romm/db-backups/`, age-encrypted, 14 days kept. `BackupJobMissing` alerts when it stops |
| Not for RomM | `Gaming/archive/` (old emulator saves, duplicates, the Unbound patch kit), `Gaming/media/covers/` (cover masters) |

The `Gaming` NFS share lets in only the Talos nodes' storage NICs (`storage/truenas/nfs-shares.tsv`, applied with `scripts/truenas-nfs.sh`). Every client acts as `hughboi` there, so files keep one owner whatever user the container runs as.

## Common tasks

- Games or BIOS from a drive on the Mac: `ROMS_SRC=<folder with roms/ and bios/> python3 apps/kubernetes/talos/apps/romm/import.py` shows what it would copy (only games the library doesn't have, under ES-DE folder names); add `APPLY=1` to copy straight to TrueNAS. Then Scan with "New platforms" ticked.
- New system: make `roms/<es-de name>/` on the share, put the games in, then Scan in the web UI. A folder name RomM doesn't know goes in `config.yaml` (`system.platforms`).
- RomM rescans the library every night (10:00 UTC, `deployment.yaml`), so copied games appear without pressing Scan.
- Covers: upload in the web UI (game, Edit, cover). Keep the original in `media/covers/`. To make the odd-shaped ones 2:3 in bulk, `python3 apps/kubernetes/talos/apps/romm/covers.py preview` (from the Mac, reads only) writes `~/gitea/romm-covers/preview.html` with SteamGridDB art to pick from and a copy of every current cover in `originals/`; then `covers.py apply <picks.json>` uploads the picks. `apply` needs a RomM client API token that may edit games, saved in the keychain: `security add-generic-password -a "$USER" -s romm-covers-token -w`. RomM locks an uploaded cover, so a rescan keeps it.
- Settings changed in the web UI's Library Management can't be saved (`config.yml` is read-only): change `config.yaml` here.
- Prove the newest dump restores (monthly, and after a MariaDB upgrade): `source talos/lab/env.sh && apps/kubernetes/talos/apps/romm/restore-drill.sh` from Athena or the Mac. It loads the dump into a scratch database in the cluster, compares every table's row count with the live one, and removes what it made. Production is only read.
- Restore the database from a dump. The share lets in only the Talos nodes, so the drill fetches the file through a pod; `FETCH=only` stops there and leaves the decrypted `./romm.sql` (name a dump as the argument for an older one). Then stop RomM so nothing writes during the load, load it, start RomM again, and delete `romm.sql`:

```bash
source talos/lab/env.sh && FETCH=only apps/kubernetes/talos/apps/romm/restore-drill.sh
```

```bash
kubectl -n romm scale deploy/romm --replicas=0 && kubectl -n romm exec -i deploy/romm-mariadb -- sh -c 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mariadb -u root' < romm.sql && kubectl -n romm scale deploy/romm --replicas=1
```
