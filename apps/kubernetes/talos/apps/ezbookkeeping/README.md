---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# ezBookkeeping

Personal bookkeeping: https://bookkeeping.hughboi.cc.

| | |
|---|---|
| Sign-in | Its own accounts |
| Database | MySQL 8.0 (`mysql.yaml`) on Longhorn `ezbookkeeping-mysql` |
| Files | Uploaded pictures: Longhorn `ezbookkeeping-storage` |
| Secrets | `ezbookkeeping-env.sops.yaml`: database passwords and `EBK_SECURITY_SECRET_KEY`. A new secret key signs everyone out |

- Moved from Docker in December 2026 as a database dump; the old files are in `apps/docker/_sunset/`.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
