# Mealie

**URL:** https://mealie.hughboi.cc
**Docs:** https://docs.mealie.io/

Self-hosted recipe manager and meal planner. Import recipes from URLs, organize them, plan meals for the week, and generate shopping lists.

## Stack

Single container. Uses Mealie's built-in SQLite database (no database variables are set in the env). All app data is in the `data` named volume (`mealie_data`).

## Volumes

| Mount | Purpose |
|---|---|
| `data` (named volume) | All Mealie data — recipes, images, users, meal plans |

## Environment Variables (`.env`, SOPS-encrypted as `.env.sops`)

This deployment uses OIDC (Pocket ID) for authentication, not Mealie's built-in signup/password flow:

| Variable | Purpose |
|---|---|
| `OIDC_AUTH_ENABLED` | `true` — log in via Pocket ID instead of local accounts |
| `OIDC_SIGNUP_ENABLED` | `true` — allow new accounts via OIDC on first login |
| `OIDC_CLIENT_ID` / `OIDC_CLIENT_SECRET` | Pocket ID OIDC client credentials |
| `OAUTH_PROVIDER_NAME` | Display name shown on the login button (`Pocket ID`) |
| `OIDC_CONFIGURATION_URL` | `https://pocket.hughboi.cc/.well-known/openid-configuration` |

## First Run

1. Put the OIDC variables above in `.env.sops` (`scripts/sops-new.sh mealie KEY...` for a new file, `scripts/sops-set.sh` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
3. Navigate to https://mealie.hughboi.cc
4. Log in with Pocket ID. `DEFAULT_EMAIL` and `DEFAULT_PASSWORD` are not set in `.env.sops`, so the built-in admin account has Mealie's upstream defaults until changed
5. Change the admin password immediately under **Profile → Security**
6. Disable signups if this is a private instance: **Admin → Site Settings → Allow Registration = Off**

## Importing Recipes

- Paste a URL into the recipe importer — Mealie scrapes the page and extracts the recipe automatically
- Supports bulk import via OPML, Nextcloud Cookbook format, or direct JSON
- Mealie-native recipe format can be exported/imported for backups

## Upgrade Notes

- All data is in the `data` named volume. The nightly `dock-prod-dumps` job (`ansible/playbooks/docker/db-dumps/`) archives it to `/home/hughboi/backups/dumps/`, which restic then backs up. For an extra copy before upgrading:
```sh
docker run --rm -v mealie_data:/data -v $(pwd):/backup alpine \
  tar czf /backup/mealie-backup-$(date +%F).tar.gz -C / data
```
- Check the [Mealie changelog](https://github.com/mealie-recipes/mealie/releases) — there have been breaking migrations between major versions (particularly v0 → v1).

## Troubleshooting

**Recipe import fails on certain URLs:**
- Some sites block scrapers. Try the "Debug Scrape" option in the importer to see what Mealie is getting back.
- Manual entry is always available as a fallback.

**Data volume fills up:**
- Mealie stores full-resolution recipe images. If space is tight, look under **Admin → Maintenance → Clean Images** to remove orphaned images.
