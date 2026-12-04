### Troubleshooting
###### Permission Denied
> These steps were for the NFS consume share `/mnt/truenas/paperless`. That share is gone (issue #68): the consume folder is now the local named volume `paperless-ngx_consume`, so they no longer apply.

1. Create user on TrueNAS for paperless. Take note of UID & GID. 
2. Create the NFS share and set the **Mapall User** to be **hughboi** and save
3. Put UID & GID in .env of docker project
4. Stand up and should be good to do

---

# Paperless-ngx

**URL:** https://paperless.hughboi.cc
**Docs:** https://docs.paperless-ngx.com/

Document management system. Scan, OCR, tag, and search all paper documents. Replaces physical filing. Documents are uploaded (mostly from the iPhone app) or dropped into the consume folder, OCR'd by Tika, converted to searchable PDF by Gotenberg, and stored with full-text search.

## Stack

| Container | Role |
|---|---|
| `paperless-webserver` | Main app + web UI |
| `paperless-db` | PostgreSQL — document metadata and search index |
| `paperless-broker` | Redis — task queue for async processing |
| `paperless-gotenberg` | Chromium-based PDF converter (converts DOCX, HTML, etc. to PDF) |
| `paperless-tika` | Apache Tika — content extraction from Office docs |

## Network Layout

- `paperless` network: internal — all five containers communicate here
- `proxy` network: webserver joins this for Traefik

## Volumes

| Mount | Purpose |
|---|---|
| `data` (named volume) | Paperless app data — index, thumbnails, classification models |
| `media` (named volume) | Stored documents (the actual files after import) |
| `export` (named volume) | Document export target |
| `consume` (named volume `paperless-ngx_consume`) | Consume directory — files placed here are auto-imported. It was the NFS share `/mnt/truenas/paperless` until that TrueNAS path went away (issue #68) |
| `pgdata` (named volume) | PostgreSQL data |
| `redisdata` (named volume) | Redis data |

## Import Flow

1. Upload in the web UI or the phone app, or put files into the `consume` volume
2. Paperless watches the consume directory and auto-imports
3. Tika extracts content from non-PDF formats
4. Gotenberg converts to searchable PDF if needed
5. OCR runs (Tesseract) and the document becomes searchable
6. Apply tags, correspondents, and document types either manually or via rules

## Key Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

| Variable | Purpose |
|---|---|
| `PAPERLESS_ADMIN_USER` | Admin account username |
| `PAPERLESS_ADMIN_PASSWORD` | Admin account password |
| `PAPERLESS_DBPASS` | Postgres password |
| `PAPERLESS_DBENGINE` | `postgresql` |
| `PAPERLESS_CONSUMER_POLLING` | Seconds between consume-directory polls (`20`) — set when the consume folder was an NFS mount (inotify doesn't reliably fire across NFS) |
| `PAPERLESS_CONSUMER_RECURSIVE` | `TRUE` — watch subdirectories of the consume directory too |
| `PAPERLESS_FILENAME_FORMAT` | `{{ original_name }}` — without this, imported files get renamed to sequential IDs instead of keeping their original name |
| `USERMAP_UID` / `USERMAP_GID` | Host UID/GID (`3001`) the container writes files as — chosen to match the TrueNAS dataset's Mapall User when the consume folder was an NFS share |

## First Run

1. Secrets are in `.env.sops` (`scripts/sops-set.sh paperless-ngx KEY` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
3. Navigate to https://paperless.hughboi.cc
4. Log in with `PAPERLESS_ADMIN_USER` and `PAPERLESS_ADMIN_PASSWORD`
5. Set up tags, document types, and correspondents under **Settings**
6. Configure auto-matching rules for automatic tagging

## Backup

```sh
# DB backup
docker exec paperless-db pg_dump -U paperless paperless > paperless-db-$(date +%F).sql

# Document backup (the actual files): see below
```

This runs every night without you: `dock-prod-dumps` (`ansible/playbooks/docker/db-dumps/`) takes a `pg_dump` of `paperless-db`, runs Paperless's own `document_exporter` into the `export` volume and archives it, and archives the `data` and `media` volumes, all into `/home/hughboi/backups/dumps/`. Restic backs that folder up. Restic does not read named volumes directly.

## Upgrade Notes

- Paperless-ngx follows a fast release cycle. Check the [changelog](https://github.com/paperless-ngx/paperless-ngx/releases) for database migration notes before upgrading.
- The DB migration runs automatically on startup — back up `pgdata` before upgrading.
- Tika and Gotenberg versions should be updated in sync with the Paperless-ngx release notes (they specify compatible versions).

## Troubleshooting

**Documents stuck in consume directory, not importing:**
- Check `docker logs paperless-webserver` for consumer errors
- Check the consume volume: `docker exec paperless-webserver ls /usr/src/paperless/consume`
- File format may be unsupported — Paperless processes PDF, images, DOCX, TXT

**OCR producing garbled text:**
- The OCR language pack for the document's language may not be installed. Add the language code to `PAPERLESS_OCR_LANGUAGES` in `.env.sops` and redeploy.

**Tika/Gotenberg not converting Office files:**
- Confirm both containers are running and healthy: `docker ps | grep paperless`
- Check that `PAPERLESS_TIKA_ENABLED=1` and the endpoint URLs are correct in compose
