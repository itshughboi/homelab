---
tags: [area/talos, type/readme]
---

# setbook on Talos

The deployment of setbook (the app and its code: `apps/setbook`; the staging copy is `../setbook-staging`): https://setbook.hughboi.cc, Pocket ID sign-in in front of every request.

- **Release:** run the Semaphore template `setbook-image`, then `kubectl -n setbook rollout restart deploy/setbook` (it pulls `:latest` from `gitea.hughboi.cc/hughboi/setbook`).
- **Audio worker:** (`apps/docker/audiolab`) `/api/machine/` skips the sign-in for dock-prod only and needs `AUDIOLAB_TOKEN` in the env secret.
- **Optional keys** in the same secret: `NTFY_URL`, `NTFY_TOKEN` (notifications), `TICKETMASTER_KEY` (tour dates). Without them those features say they are off. The usual way to fill these in is the app itself (Settings, Connections), which wins over the secret.
- **Secrets:** `setbook-env.sops.yaml`, made with `apps/kubernetes/talos/secret.sh put apps/setbook setbook setbook-env POSTGRES_PASSWORD SETBOOK_OWNER_EMAIL`. The owner's email is in it, so it stays out of the public copy of this repo. setlist.fm is connected later in the app (Settings → setlist.fm), not here.
- **Database:** PostgreSQL 16 on a 10 GiB Longhorn volume (the poster pictures are in it), in Longhorn's nightly backups. setbook applies its own schema at start.
- **Network:** only Traefik reaches the app and only the app reaches the database (`networkpolicies.yaml`): setbook trusts the `X-Auth-Request-Email` header from oauth2-proxy.
- **Logs:** `kubectl -n setbook logs deploy/setbook` (JSON; the daily setlist.fm sync logs how many shows it saved, the poster run what it added).
