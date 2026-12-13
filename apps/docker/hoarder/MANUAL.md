# Hoarder by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Put `NEXTAUTH_SECRET`, `NEXTAUTH_URL`, `MEILI_MASTER_KEY` and the `OAUTH_*` variables in `.env.sops` (`scripts/sops-new.sh hoarder KEY...` for a new file, `scripts/sops-set.sh` on Athena to change one; `.env.example` lists them)
2. Optionally add `OPENAI_API_KEY` for AI features (not set in `.env.sops` today)
3. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
4. Navigate to https://hoarder.hughboi.cc and sign in with Pocket ID
