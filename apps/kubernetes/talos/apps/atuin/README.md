---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# atuin

Sync for shell history: `Ctrl-R` on one machine finds commands typed on another. The address, https://atuin.hughboi.cc, is for the atuin client; there is no web page.

| | |
|---|---|
| Sign-in | Its own account, made by hand (below). No Pocket ID: the client cannot do that login |
| Data | SQLite on Longhorn `atuin-data`, encrypted on the client with a key this server never sees |
| Secrets | None here. The key is the output of `atuin key` on a client; it belongs in Vaultwarden, because without it the history cannot be read |

- Registration is closed. Make the account once, after the first deploy (it asks for a password): `kubectl -n atuin exec -it deploy/atuin -- atuin-server admin user create --email me@example.com me`
- On each machine: `atuin login -u me`, then `atuin sync`. The client's settings are in the dotfiles repo.
- Keep the server at the clients' version or newer.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
