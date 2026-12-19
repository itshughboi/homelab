---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# Traefik on dock-prod

**Docs:** https://doc.traefik.io/traefik/

Since 2026-12-15 this is no longer the front door. `*.hughboi.cc` points at the edge VM's Traefik (`apps/docker/edge`), which answers most names itself and passes the rest here: today the apps still on dock-prod (Jellyfin, both Immich instances), the torrent VM's web apps (file routes in `data/config.yaml`) and dock-prod's own UIs. It reads Docker labels from the containers on dock-prod. It retires with dock-prod (Roadmap, Phase 4); a new service never gets a route here, it gets one on the edge.

## Stack

Single container. Mounts:
- `docker.sock:ro` — to discover containers and read their labels
- `acme.json` — Let's Encrypt certificate storage (must be `chmod 600`, or Traefik refuses to use it)
- `traefik.yaml` and `config.yaml` — static and dynamic config (both `:ro`; mounted as `/traefik.yml` and `/config.yml` in the container)
  - `config.yaml` holds file routes to other hosts: the two archivers on the torrent VM (in use), and Gitea, Semaphore, TrueNAS and the monitoring names from before the edge (unused: the edge answers those names itself)
- `/var/log/traefik` — Traefik's own log (`traefik.log`). The access log goes to stdout → Loki (capped locally) since CrowdSec was retired

## TLS

All certificates are issued via Cloudflare DNS challenge (no port 80 required for cert issuance). The Cloudflare API token is passed as a Docker secret from `./cf_api_token.txt` next to the compose file. That file is not in git: it is stored encrypted as `cf_api_token.txt.sops`, and the deploy (Semaphore `sops-deploy`, on merge) decrypts it on Athena and copies it to dock-prod before starting Traefik.

Wildcard cert covers `*.hughboi.cc`:
```yaml
tls:
  domains[0].main: hughboi.cc
  domains[0].sans: "*.hughboi.cc"
```

## Ports

| Port | Purpose |
|---|---|
| `80` | HTTP — all traffic redirected to HTTPS |
| `443` | HTTPS |
| `8082` | Prometheus metrics (entrypoint `metrics`). **Not published**: only reachable on the Docker `proxy` network, where dock-prod's Alloy scrapes it and pushes it to the central Prometheus (`apps/docker/alloy-dock-prod`) |

## Dashboard Access

The dashboard is at https://traefik.hughboi.cc behind HTTP basic auth. Credentials are set via `TRAEFIK_DASHBOARD_CREDENTIALS` in `.env.sops` (htpasswd format). Generate with:
```sh
echo $(htpasswd -nb username password) | sed -e 's/\$/\$\$/g'
```
Double the `$` signs because Docker Compose interpolates `$`.

## A container on dock-prod

The labels that route one of dock-prod's own containers are in its `compose.yaml` (`traefik.enable=true`, a `Host()` rule, `tls.certresolver=cloudflare`, the `proxy` network); copy them from Jellyfin's. New services don't go on dock-prod.

## Upgrade Notes

- `acme.json` stores all TLS certificates. Back it up — losing it means re-issuing all certs.
- Check [Traefik migration docs](https://doc.traefik.io/traefik/migration/v2-to-v3/) when crossing major versions (v2 → v3 had label format changes).
- After upgrading, verify the dashboard loads and a few services are reachable before considering the upgrade successful.

## Troubleshooting

**Service returns "404 Not Found" from Traefik:**
- Check that the container is on the `proxy` network: `docker network inspect proxy | grep container_name`
- Verify the `traefik.enable=true` label is set
- Check router rules in the Traefik dashboard under **HTTP → Routers**

**TLS certificate not issuing:**
- Check `docker logs traefik` for ACME errors
- Verify the CF API token has `Zone:DNS:Edit` permission for the `hughboi.cc` zone
- `acme.json` must be `chmod 600` or Traefik will refuse to write to it

**Dashboard returning 401:**
- Regenerate credentials with `htpasswd` and make sure `$` signs are doubled in the env var