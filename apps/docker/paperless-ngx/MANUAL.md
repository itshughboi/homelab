# Paperless-ngx by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Secrets are in `.env.sops` (`scripts/sops-set.sh paperless-ngx KEY` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
3. Navigate to https://paperless.hughboi.cc
4. Log in with `PAPERLESS_ADMIN_USER` and `PAPERLESS_ADMIN_PASSWORD`
5. Set up tags, document types, and correspondents under **Settings**
6. Configure auto-matching rules for automatic tagging
