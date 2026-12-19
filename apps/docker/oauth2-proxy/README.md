---
tags: [area/docker, type/readme]
---

# oauth2-proxy

The Pocket ID login in front of routes whose app has no login of its own, on the auth VM (`10.10.10.16:4180`). Same idea as the one in the Talos cluster (`auth.talos.hughboi.cc`), for things behind Traefik on dock-prod and the edge VM. The old container on dock-prod is stopped and kept (sunset).

- **Use it on a route:** add the middleware `pocket-login` to a router: on the edge in `apps/docker/edge/dynamic/routes.yaml`, on dock-prod in `apps/docker/traefik/data/config.yaml` (from a Docker label: `pocket-login@file`). Keep `lan-and-tailscale` in front of it
- **Who gets in:** members of the Pocket ID group `admin`. One sign-in covers every route that uses it, for 7 days
- **Address:** `https://auth.hughboi.cc` (LAN and Tailscale only). Sign out: `https://auth.hughboi.cc/oauth2/sign_out`
- **Secrets:** `.env.sops` holds the Pocket ID client and the cookie secret. It was made with one command, from the Mac, on a branch: `openssl rand -base64 32 | tr '+/' '-_' | PKCE=true scripts/pocket-id-client.sh oauth2-proxy "oauth2-proxy (dock-prod)" https://auth.hughboi.cc/oauth2/callback OAUTH2_PROXY_CLIENT_ID OAUTH2_PROXY_CLIENT_SECRET OAUTH2_PROXY_COOKIE_SECRET`
- **How it works:** Traefik (the edge's and dock-prod's) asks `http://10.10.10.16:4180/` about each request (forwardAuth). Signed in: 202 and the request goes through. Not signed in: a redirect to Pocket ID, then back to the page you wanted
- **State:** none. The session lives in the browser cookie `_dock_oauth2_proxy`; restarting or recreating the container signs nobody out
