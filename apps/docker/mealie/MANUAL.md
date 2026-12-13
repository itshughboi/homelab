# Mealie by hand

Last checked against the automation: 2026-12-08. How it deploys and where its secrets live: [README.md](README.md). These are the one-time steps in the app itself, for a fresh install.

## First Run

1. Put the OIDC variables above in `.env.sops` (`scripts/sops-new.sh mealie KEY...` for a new file, `scripts/sops-set.sh` on Athena to change one)
2. Merge to `main`: deploy on merge runs Semaphore `sops-deploy` on dock-prod
3. Navigate to https://mealie.hughboi.cc
4. Log in with Pocket ID. `DEFAULT_EMAIL` and `DEFAULT_PASSWORD` are not set in `.env.sops`, so the built-in admin account has Mealie's upstream defaults until changed
5. Change the admin password immediately under **Profile → Security**
6. Disable signups if this is a private instance: **Admin → Site Settings → Allow Registration = Off**
