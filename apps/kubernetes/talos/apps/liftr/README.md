---
tags: [area/talos, type/readme]
reviewed: 2026-12-24
---

# Liftr on Talos

The deployment of Liftr (the app and its code: `apps/liftr`): https://liftr.hughboi.cc, Pocket ID sign-in in front of every request.

- **Release:** merge the change; the Semaphore template `liftr-image` builds it (tests included), then `kubectl -n liftr rollout restart deploy/liftr` (it pulls `:latest` from `gitea.hughboi.cc/hughboi/liftr`).
- **Secrets:** `liftr-env.sops.yaml` (`POSTGRES_PASSWORD`, `LIFTR_OWNER_EMAIL`: the one email the app lets in, kept out of the public copy of this repo, and `MEALIE_TOKEN`) and `gitea-registry.sops.yaml` (a read-only login for the image pull, made by `scripts/gitea-registry-logins.sh liftr`).
- **Database:** PostgreSQL 16 on a 2 GiB Longhorn volume, in Longhorn's nightly backups. The app applies its own schema at start and adds the starter exercises and two routines once, when the table is empty.
- **Network:** only Traefik reaches the app (and Homepage, for its `/healthz` check) and only the app reaches the database (`networkpolicies.yaml`): Liftr trusts the `X-Auth-Request-Email` header from oauth2-proxy and refuses everyone when `LIFTR_OWNER_EMAIL` is unset.
- **Mealie link:** make an API token in Mealie (your profile, API Tokens: Mealie cannot make one from a script when you sign in through Pocket ID, so this is the one by-hand step), then `pbpaste | scripts/liftr-mealie-token.sh` (or run it and type the token at the hidden prompt), commit `liftr-env.sops.yaml` and merge. Argo CD applies it and Reloader restarts Liftr. Liftr reaches Mealie in-cluster (`MEALIE_URL`), and Mealie's `allow-from-liftr` network policy lets only Liftr's pod in on port 9000.
- **Logs:** `kubectl -n liftr logs deploy/liftr`.
- **The look** is `apps/liftr/web/theme.css` and `custom.css`; a change deploys like any release.
