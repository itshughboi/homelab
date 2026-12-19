---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Grimmory

The book library: https://grimmory.hughboi.cc.

| | |
|---|---|
| Sign-in | Pocket ID or its own accounts |
| Books | TrueNAS `The Archive/Grimmory`: `books/` and `bookdrop/` (the import folder), over NFS. The share maps every client to the service user `grimmory` (3203) |
| App data | Longhorn `grimmory-data` |
| Database | MariaDB 11.4 (`mariadb.yaml`) on Longhorn `grimmory-mariadb`: a database never goes over NFS |
| Secrets | `grimmory-env.sops.yaml`: database passwords |

- Add books: put them in `bookdrop/` and confirm them in the web page.
- The first start after an update can take up to 5 minutes (Java and database migrations). Not stuck.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
