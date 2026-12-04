# Immich — Eros

**URL:** https://eros.hughboi.cc
**Docs:** https://immich.app/docs/

Second Immich instance for a separate photo library. Runs independently from the `home` instance with its own database, storage, and ML container.

## Stack

Same architecture as `immich/home` — see [../home/README.md](../home/README.md) for full service descriptions.

| Container | Role |
|---|---|
| `immich_server_eros` | Main API + web UI |
| `immich_machine_learning-eros` | Face recognition, CLIP, smart albums |
| `immich_redis-eros` | Job queue |
| `immich_postgres-eros` | Database |

## Key Differences from Home Instance

- **GPU access:** Same as home: the server extends `vaapi` in `hwaccel.transcoding.yaml` (`/dev/dri` pass-through) for hardware-accelerated transcoding, and the ML container uses OpenVINO via `hwaccel.ml.yaml`. There is no `group_add` in the compose file today.
- **Upload storage:** `/mnt/truenas/liyah/immich` (the Liyah share on TrueNAS)
- **External media:** `/mnt/truenas/liyah:/mnt/media/liyah`
- **ML cache:** the named volume `immich-eros_immich-cache`. It used to be `/mnt/truenas/eros/cache`; that share is no longer mounted (retired 2026-11-14, `ansible/playbooks/docker/nfs-mounts`).
- **Network:** `eros` (internal), `proxy` (Traefik)

## Volumes

| Mount | Purpose |
|---|---|
| `/mnt/truenas/liyah/immich` | Uploaded photos and videos |
| `/mnt/truenas/liyah:/mnt/media/liyah` | External NFS media library |
| `immich-eros_immich-cache` | ML model cache (named volume) |
| `immich-eros_immich-postgres-eros` | PostgreSQL data (named volume) |

## Environment Variables (`.env`)

Same as the home instance (in `.env.sops`), with these notes:

| Variable | Purpose |
|---|---|
| `IMMICH_TELEMETRY_INCLUDE` | Which Immich metrics to expose |
| `IMMICH_VERSION` | Image tag — defaults to `release` if unset |

`UPLOAD_LOCATION` is not used: the upload path is written directly in `compose.yaml`. `DB_STORAGE_TYPE` is not set here.

## Render Group

The compose file no longer has a `group_add` line; the server gets `/dev/dri` through `hwaccel.transcoding.yaml`. On the host, `/dev/dri/renderD128` belongs to the `render` group, which is what grants access for Intel Quick Sync / VA-API transcoding. If transcoding loses access, check the GID with:
```sh
stat -c "%g" /dev/dri/renderD128
```
and add a `group_add` with that GID to the server service.

## First Run

Same as the home instance — see [../home/README.md](../home/README.md#first-run).

## Upgrade Notes

Same process as the home instance. Both instances should be upgraded together to keep them on the same Immich version. Mixing versions between eros and home is fine (they're independent stacks) but keeping them in sync makes maintenance simpler.

## Troubleshooting

Same as the home instance — see [../home/README.md](../home/README.md#troubleshooting).

**GPU transcoding not working (eros-specific):**
- Verify `/dev/dri` is accessible: `ls -la /dev/dri/`
- Check the render group's GID: `stat -c "%g" /dev/dri/renderD128` (see Render Group above)
- Check `docker logs immich_server_eros` for VA-API initialization messages
