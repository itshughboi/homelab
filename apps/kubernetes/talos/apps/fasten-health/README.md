---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Fasten Health

Personal health records in one place: https://fastenhealth.hughboi.cc.

| | |
|---|---|
| Sign-in | Its own accounts |
| Database | SQLite on Longhorn `fasten-health-db` |
| Settings | `fasten-health-config.sops.yaml`: the whole `config.yaml`, encrypted because it holds the key that signs logins |
| Secrets | `fasten-health-env.sops.yaml`: `FASTEN_ENCRYPTION_KEY` |

- Health data: keep it off any share, and never put a real record in an issue or a log.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
