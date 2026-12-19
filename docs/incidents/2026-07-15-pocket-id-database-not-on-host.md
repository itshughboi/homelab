---
tags: [area/docker, type/incident]
reviewed: 2026-12-18
---

# 2026-07-15: the Pocket ID database was never on the host

Moved from `apps/docker/pocket-id/README.md`. The rule that came out of it (after any change to the `volumes:` line, check the database is on the host) is in that README.

> **Verify the bind mount is actually landing on the host after any compose change.** Production ran for months (since April 2026) with a broken mount — a stray trailing `"` in `compose.yaml`'s volumes line meant the container's real database (`pocket-id.db`) was writing to its own ephemeral layer, not the bind-mounted host path at all. `docker restart` preserves that layer so nothing looked wrong day-to-day, but a `docker compose down`+`up` (any normal redeploy) would have destroyed the entire SSO database with zero warning. Caught and fixed during the SOPS migration (commit `6b1daf6`) — real data was rescued via `docker cp pocket-id:/app/data ...` before the fix landed. If you ever touch this compose file's `volumes:` line again: after redeploying, confirm real files exist at `/home/hughboi/data/pocket_id/data/` on the **host** (not just inside the container) — `ls -la /home/hughboi/data/pocket_id/data/` should show `pocket-id.db`.
