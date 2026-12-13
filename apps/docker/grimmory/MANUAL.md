# Grimmory by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Navigate to https://grimmory.hughboi.cc and create the admin account
2. Drop EPUB/MOBI/PDF/CBZ/etc. files into `/home/hughboi/data/grimmory/bookdrop` for automatic import, or upload directly in the UI
3. Optional: wire up Pocket-ID OIDC (see other services' READMEs, e.g. `hoarder`, for the `OAUTH_*` var pattern) if you want SSO instead of local accounts — set `FORCE_DISABLE_OIDC=false` (already the default here) and add the OIDC env vars once configured
