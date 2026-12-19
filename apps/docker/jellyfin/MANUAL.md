---
tags: [area/docker, type/manual]
---

# Jellyfin by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod (it also builds the exporter image)
2. Navigate to https://jellyfin.hughboi.cc
3. Complete the setup wizard — add libraries pointing to `/Films`, `/TVShows`, `/Music`, `/Concerts`
4. Let the initial scan complete (can take a while for large libraries)
