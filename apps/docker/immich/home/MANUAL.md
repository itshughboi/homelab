---
tags: [area/docker, type/manual]
---

# Immich — Home by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Put the variables above in `.env.sops` (`scripts/sops-new.sh immich/home KEY...` for a new file, `scripts/sops-set.sh` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` (service `immich/home`) on dock-prod
3. Navigate to https://immich.hughboi.cc
4. Create the admin account on the welcome screen
5. Install the Immich mobile app and configure server URL to `https://immich.hughboi.cc`
6. Enable automatic backup in the app settings
