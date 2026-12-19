---
tags: [area/talos, type/history]
---

# 2026-10-21: Hoarder became Karakeep

Moved from `apps/docker/hoarder/README.md`.

Hoarder was renamed Karakeep upstream; `hoarder-app/hoarder` stopped at 0.32.0. The container is now `ghcr.io/karakeep-app/karakeep:0.33.2` with the same data volume and env vars; Karakeep migrates the database on first start, one way. Rollback = restore the backup taken just before, then go back to `hoarder-app/hoarder:0.32.0`:

```sh
