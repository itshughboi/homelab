---
tags: [area/docs, type/readme]
reviewed: 2026-12-18
---

# Incidents

What went wrong, how it was found and fixed, and what changed so it can't happen the same way again. Each write-up is written once and not edited afterwards; the rule that came out of it lives in the README it belongs to. Decisions: [docs/adr](../adr/README.md); migrations and other stories: [docs/history](../history/README.md).

| Date | What |
|---|---|
| 2026-10-20 | [Unbound failed one lookup in three over IPv6](2026-10-20-unbound-ipv6-servfail.md) |
| 2026-07-17 | [The restic repository came up empty](2026-07-17-restic-repo-lost.md) |
| 2026-07-16 | [Widening Docker's address pool took dock-prod down](2026-07-16-docker-network-pool.md) |
| 2026-07-15 | [The Pocket ID database was never on the host](2026-07-15-pocket-id-database-not-on-host.md) |
| 2026-06-04 | [A firewall change locked out the whole network](2026-06-04-unifi-firewall-lockout.md) |

A new one: `YYYY-MM-DD-<topic>.md` with what happened, impact, cause, fix, and what changed; a row at the top of this table.
