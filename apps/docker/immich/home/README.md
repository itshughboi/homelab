---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# Immich — Home

**URL:** https://immich.hughboi.cc **Docs:** https://immich.app/docs/

Self-hosted photo and video library. Replaces Google Photos. Used for the main household photo library with automatic backup from phones.

By hand (first run, a fresh install): [MANUAL.md](MANUAL.md).

## Stack

| Container | Image | Role |
|---|---|---|
| `immich_server` | `immich-server` | Main API + web UI |
| `immich_machine_learning` | `immich-machine-learning` | Face recognition, CLIP search, smart albums |
| `immich_redis` | `valkey/valkey` | Job queue and session cache |
| `immich_postgres` | `immich-app/postgres` | Database (PostgreSQL with pgvector for ML search) |

Machine learning uses OpenVINO for Intel GPU acceleration (`SYS_ADMIN` cap + `apparmor=unconfined` required). The server itself also gets GPU access for video transcoding: it extends the `vaapi` service in `hwaccel.transcoding.yaml`, which passes `/dev/dri` through (no `group_add` in the compose file today) — same pattern as `apps/docker/immich/immich-2`. The ML container extends the `hwaccel` service in `hwaccel.ml.yaml` (also `/dev/dri`). Both files are in this folder now. Fixed 2026-07-18: this was previously broken (`extends: hwaccel.transcoding.yaml`, a file that doesn't exist anywhere in the repo, and the ML service extended a nonexistent `hwaccel` service name instead of the real `openvino` one in `hwaccel.ml.yaml`) — see [Gitea issue #48](https://gitea.hughboi.cc/hughboi/homelab/issues/48).

## Network Layout

- `immich` network: all four services communicate on it (not marked `internal` in `compose.yaml`)
- `proxy` network: immich-server joins this for Traefik routing

## Volumes

| Mount | Purpose |
|---|---|
| `/home/hughboi/data/immich/upload/` | Uploaded photos and videos (the main library) |
| `/mnt/truenas/immich` | External media library (read-only NFS mount) |
| `/etc/localtime:ro` | Timezone sync |
| `immich-cache` (named volume `immich_immich-cache`) | ML model cache |
| `immich-postgres` (named volume `immich_immich-postgres`) | PostgreSQL data |

## Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

| Variable | Purpose |
|---|---|
| `IMMICH_VERSION` | Image tag to use — defaults to `release` if unset |
| `DB_PASSWORD` | Postgres password |
| `DB_USERNAME` | Postgres user |
| `DB_DATABASE_NAME` | Database name |
| `DB_STORAGE_TYPE` | `SSD` or `HDD` — tunes Postgres for the storage type |
| `TZ` | Timezone |

## External Library

The TrueNAS NFS mount at `/mnt/truenas/immich` is configured as an external library. To set this up:

1. In Immich UI → Administration → External Libraries → Create Library
2. Set the path to `/external-media`
3. Enable periodic scans or trigger manually

## Mobile App Backup

The Immich app backs up photos automatically when on WiFi. The upload path on the host is `/home/hughboi/data/immich/upload/`. Verify NFS or local storage has enough space before enabling backup on a large library.

## Upgrade Notes

> **Critical:** Always upgrade the server and machine learning containers together. They must be on the same version.

The `IMMICH_VERSION` env var controls both images. To upgrade:
1. Update `IMMICH_VERSION` in `.env.sops` to the new version (e.g. `v2.8.0`): `scripts/sops-set.sh immich/home IMMICH_VERSION` on Athena, then commit
2. Merge to `main`: deploy on merge pulls the images and recreates the containers
3. The server runs DB migrations automatically on startup — check `docker logs immich_server` for success

Immich v4 (2026-12-24): server and machine learning at `v4.0.1`. The database stays at Postgres 14 with VectorChord 0.4.3 (v4's minimum is 0.4; Postgres 19 is optional and a later, separate change). The server has a `/cache` volume (`immich_immich-server-cache`), and machine learning uses the v2 models, so smart search and faces re-run after the upgrade. v2 mobile apps no longer connect: update the phone app.

Smart search uses `ViT-SO400M-16-SigLIP2-384__webli`, set in `compose.yaml` as `IMMICH_CONFIG_MACHINE_LEARNING_CLIP_MODEL_NAME` (the web UI field is locked while it is set). It is the most accurate model in Immich's benchmark, about 3.9 GB of memory, so the machine-learning container is capped at 8 GB. After a change of model, run Administration > Jobs > Smart Search > All.

Check the [Immich release notes](https://github.com/immich-app/immich/releases) — breaking migrations do occur between versions. Do not skip multiple major versions.

## Backup

The Postgres database is critical — it contains all photo metadata, albums, faces, and sharing state. The raw photo files in `upload/` are also irreplaceable.

```sh
# Backup DB
docker exec immich_postgres pg_dumpall -U $DB_USERNAME > immich-db-$(date +%F).sql

# Backup upload directory (via restic)
# Restic handles /home/hughboi/data/immich automatically
```

The Postgres data is in a named volume, which restic does not see directly; the nightly `dock-prod-dumps` job (`ansible/playbooks/docker/db-dumps/`) dumps it (`pg_dump -Fc`, checked with `pg_restore --list`) for both instances, and restic ships the dumps. Whether Immich's own scheduled database dumps (written under `upload/backups/`) are on is a setting in the UI, not in git.

## Troubleshooting

**Machine learning jobs failing:**
- Check `docker logs immich_machine_learning`
- The ML container needs the model cache warmed up on first run — models download on first use, which takes a few minutes

**Photos not appearing after upload:**
- Trigger a library rescan: Administration → Jobs → Library → Run
- Check `docker logs immich_server` for processing errors

**Postgres connection errors:**
- Verify the DB container is healthy: `docker exec immich_postgres pg_isready`
- Check that `DB_*` env vars in `.env.sops` match what's set in the postgres environment
