# SearXNG by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
2. SearXNG creates default config files in the `searxng-config` volume on first start
3. Navigate to https://search.hughboi.cc — should be working immediately
4. Customize `settings.yml` to enable/disable engines, change theme, etc. (see Config Files above for how to edit)
5. Restart after any `settings.yml` changes: `docker restart searxng`
