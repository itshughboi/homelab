# Tube Archivist by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Secrets are in `.env.sops` (`scripts/sops-set.sh tube-archivist KEY` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod (Elasticsearch takes 60+ seconds to become healthy)
3. Navigate to https://yt.hughboi.cc
4. Log in with `TA_USERNAME` and `TA_PASSWORD`
5. Go to **Settings → Application** and configure download quality, thumbnails, etc.
6. Set **Settings → Application → PO Token Provider URL** to `http://bgutil-provider:4416`
7. Add channels to subscribe to under **Channels → Add**
