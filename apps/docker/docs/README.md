---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# docs — self-hosted Hugo site

The internal equivalent of GitHub Pages: serves the Hugo docs at `https://docs.hughboi.cc` behind the edge VM's Traefik. Live since 2026-10-21; on Athena (port 3003) since 2026-12-15, on dock-prod before.

| | |
|---|---|
| **Source of truth** | `docs/` (built by `docs/hugo/sync.sh` + Hugo) |
| **Image** | locally built (multi-stage `Dockerfile` → nginx); not pulled |
| **Domain** | `docs.hughboi.cc` (internal, not gated) |
| **Deploy** | deploy-on-merge: any merge touching `docs/` or `apps/docker/docs/` (Semaphore `sops-deploy`, plain, on Athena) |

## Deploy paths
- **Gitea (this):** live at https://docs.hughboi.cc since 2026-10-21. Gitea has no Pages feature, so deploy-on-merge builds this image on Athena from its repo checkout (`pull_policy: build`) and replaces the container. The build context is only `docs/` (`Dockerfile.dockerignore`): the host's checkout also holds live app data. Immutable: each deploy builds a fresh image. The old `docs-deploy.yaml` workflow is gone: the runner can't reach dock-prod's Docker.

This is the only docs site. The GitHub Pages copy was retired on 2026-10-24 ([`.github/_sunset/`](../../../.github/_sunset/README.md)); its last build stays online until Pages is switched off in the GitHub repo's settings.

## Manual bring-up
Normally not needed: a merge deploys it. By hand, on Athena:
```sh
cd ~/homelab && git pull
docker compose -f apps/docker/docs/compose.yaml up -d --build
```
The build context is the **repo root** (the Hugo build needs `docs/` + `sync.sh` + `go.mod`). `BOOK_REPO` is overridden to internal Gitea so the "Edit this page" links point there (the `hugo.toml` default is the public GitHub repo, for the Pages site).

## To gate access (optional)
Not gated today. Authentik, the old forward-auth, is retired ([`apps/docker/_sunset/authentik/`](../_sunset/authentik/)), and dock-prod's Traefik has no forward-auth middleware.
