---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Hoarder (Karakeep)

Bookmarks, notes and page archives: https://hoarder.hughboi.cc. The software is Karakeep, Hoarder's new name; the folder, the hostname and the namespace keep the old one.

| | |
|---|---|
| Sign-in | Pocket ID. A sign-in lands in the account with the same email (safe here: Pocket ID is the only provider and it is ours) |
| Data | Bookmarks, archives and the SQLite database: Longhorn `hoarder-data` |
| Search | Meilisearch (`meilisearch.yaml`) on Longhorn `hoarder-meilisearch`; can be rebuilt from Karakeep's admin page |
| Screenshots | A headless Chrome next to the app in the same pod |
| Secrets | `hoarder-env.sops.yaml` (from Docker) and `hoarder-oidc.sops.yaml` (the Pocket ID client, made by `sso-clients.sh`), listed last so its two values win |

- Sign-in works only on the production name: `NEXTAUTH_URL` and the Pocket ID client's callback both name it.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
