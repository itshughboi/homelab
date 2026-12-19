---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Paperless-ngx

Scanned and digital documents, searchable: https://paperless.hughboi.cc.

| | |
|---|---|
| Sign-in | Its own accounts |
| Documents | TrueNAS `The Archive/Paperless` (encrypted): `media/` and `consume/` (the import folder), over NFS. The share maps every client to the service user `paperless-ngx` (3202), and Paperless runs as the same number |
| Database | PostgreSQL 15 (`postgres.yaml`) on Longhorn `paperless-postgres`; Redis for the queue |
| Search index, exports | Longhorn `paperless-data`, `paperless-export` |
| Office files and mail | Tika and Gotenberg (`support.yaml`), no data of their own |
| Secrets | `paperless-env.sops.yaml` |

- Add a document: drop it in `consume/`, or upload it in the web page. The file disappears from `consume/` once it is imported.
- The documents and the database belong together: restore both from the same night. Restored from its Longhorn backup on 2026-12-19: database up in 53 s, all documents listed.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
