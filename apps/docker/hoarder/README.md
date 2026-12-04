# Hoarder

**URL:** https://hoarder.hughboi.cc
**Docs:** https://docs.hoarder.app/

AI-powered bookmarking app. Save links, it screenshots the page, archives the content, extracts text, and uses an LLM to auto-tag and summarize. Search across everything later.

## Stack

Three containers:

| Container | Image | Role |
|---|---|---|
| `hoarder` | `ghcr.io/karakeep-app/karakeep` (Hoarder's new name, since 2026-10-21) | Main app + API |
| `hoarder-chrome` | `zenika/alpine-chrome` (Docker Hub; `gcr.io/zenika-hub` now returns 401) | Headless Chrome — screenshots and page archiving |
| `hoarder-search` | `getmeili/meilisearch` | Full-text search index |

Chrome needs internet access to browse and archive URLs. The `hoarder` network is therefore not `internal`.

## Volumes

| Mount | Purpose |
|---|---|
| `data` (named volume) | All bookmark data, screenshots, archived content |
| `meilisearch` (named volume) | Search index |

> [!WARNING]
> These volumes used to have no explicit `name:` in `compose.yaml`, so Docker Compose prefixed them with the **compose project name** (the basename of the directory). `compose.yaml` now sets `name: hoarder_data` and `name: hoarder_meilisearch`, so the names no longer depend on the directory or project name. If those `name:` lines are ever removed, a deploy from a differently-named directory would silently create **brand-new empty volumes** instead of attaching to your real bookmark data — no error, no warning. To verify: `docker compose config | tail -5` should show
> `hoarder_data`/`hoarder_meilisearch`. See
> [docs/Backup-Recovery.md](../../../docs/Backup-Recovery.md#ad-hoc-back-up-a-docker-named-volume-before-a-risky-change)
> for the full check + backup pattern used when this was originally migrated.

**Status:** migrated to SOPS and deployed via `sops-deploy`/Semaphore — confirmed healthy and
confirmed attached to the pre-existing `hoarder_data`/`hoarder_meilisearch` volumes (verified
`docker compose config | tail -5` showed the right names *before* cutover, and `docker volume ls`
showed the same two volumes, unchanged, after). No manual SSH needed for the deploy itself.

## Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

| Variable | Purpose |
|---|---|
| `OAUTH_WELLKNOWN_URL` / `OAUTH_CLIENT_ID` / `OAUTH_CLIENT_SECRET` / `OAUTH_PROVIDER_NAME` | Sign-in with Pocket ID (OIDC) |
| `NEXTAUTH_SECRET` | Random secret for session signing — generate with `openssl rand -base64 32` |
| `NEXTAUTH_URL` | Must match the public URL: `https://hoarder.hughboi.cc` |
| `MEILI_MASTER_KEY` | Meilisearch master key — generate with `openssl rand -base64 32` |
| `OPENAI_API_KEY` | Optional — enables AI tagging and summarization |
| `OPENAI_BASE_URL` | Override to point at a local Ollama or other OpenAI-compatible endpoint |

## First Run

1. Put `NEXTAUTH_SECRET`, `NEXTAUTH_URL`, `MEILI_MASTER_KEY` and the `OAUTH_*` variables in `.env.sops` (`scripts/sops-new.sh hoarder KEY...` for a new file, `scripts/sops-set.sh` on Athena to change one; `.env.example` lists them)
2. Optionally add `OPENAI_API_KEY` for AI features (not set in `.env.sops` today)
3. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
4. Navigate to https://hoarder.hughboi.cc and sign in with Pocket ID

## Using a Local LLM (Ollama)

Instead of OpenAI, point Hoarder at a local Ollama instance:
```
OPENAI_BASE_URL=http://10.10.10.10:11434/v1
OPENAI_API_KEY=ollama
```
Set `INFERENCE_TEXT_MODEL` and `INFERENCE_IMAGE_MODEL` to the Ollama model names you have pulled.

## Upgrade Notes

- Both `data` and `meilisearch` named volumes persist across upgrades. The nightly `dock-prod-dumps` job archives `hoarder_data` to `/home/hughboi/backups/dumps/` for restic; the search index is not backed up (it rebuilds).
- Meilisearch occasionally requires a full re-index after major version bumps — Hoarder handles this automatically on startup, but it may take a few minutes.
- Keep `hoarder` and `hoarder-search` version pins in sync (check the Hoarder release notes for the required Meilisearch version).

## Troubleshooting

**Screenshots not generating:**
- Check Chrome container logs: `docker logs hoarder-chrome`
- Chrome listens on port 9222. Verify the main app can reach it: `docker exec hoarder wget -qO- http://chrome:9222/json/version`

**Search not returning results:**
- Meilisearch may need to re-index. Check `docker logs hoarder-search`
- Trigger a manual re-index from Hoarder admin settings if available

**AI tags not appearing:**
- Confirm `OPENAI_API_KEY` is set and valid
- Check logs for rate limit or auth errors from the AI provider

**Forgot which account/email you registered with:**
- Hoarder stores users in its own internal SQLite DB (`db.db` inside the `data` volume) — no
  separate user-management UI or CLI command ships with the image. Copy the DB out (never query
  the live file directly) and inspect it read-only:
  ```sh
  docker cp hoarder:/data/db.db /tmp/hoarder-db-readonly.db
  sqlite3 /tmp/hoarder-db-readonly.db "SELECT id, email, name FROM user;"
  rm /tmp/hoarder-db-readonly.db   # don't leave a copy of the user table lying around
  ```
  If `sqlite3` isn't installed on the host, `sudo apt install sqlite3` (Ubuntu) first. This same
  copy-out-then-query pattern works for any SQLite-backed container, not just this one.

## Hoarder → Karakeep (2026-10-21)

Hoarder was renamed Karakeep upstream; `hoarder-app/hoarder` stopped at 0.32.0. The container is now
`ghcr.io/karakeep-app/karakeep:0.33.2` with the same data volume and env vars; Karakeep migrates the
database on first start, one way. Rollback = restore the backup taken just before, then go back to
`hoarder-app/hoarder:0.32.0`:

```sh
# on dock-prod, with the stack stopped (docker compose -p hoarder stop)
cd /tmp && tar -xzf /home/hughboi/backups/hoarder/hoarder-data-pre-karakeep-<time>.tar.gz
V=$(docker volume inspect hoarder_data --format '{{.Mountpoint}}')
sudo tar -C "$V" -xf rest.tar && sudo cp db.db "$V/db.db" && sudo rm -f "$V"/db.db-wal "$V"/db.db-shm
```

The folder, project and volume names stay `hoarder` so nothing else moves. Upstream now ships its own
Chrome image (`alpine-chrome` is no longer fetchable for new pulls); the pinned one here still works.
Swap it when it next needs changing.
