---
tags: [area/backups, type/history]
---

# 2026-10-21: Pocket ID login for Vaultwarden, tried and removed

Moved from `apps/docker/vaultwarden/README.md`. Vaultwarden is zero-knowledge: the master password must still decrypt the vault after any login, so SSO only added a dependency on Pocket ID. `compose.yaml` passes no `SSO_*` variable; `.env.sops` still holds the unused `SSO_CLIENT_SECRET`.

> Not in use. Tried on 2026-10-21 and removed: Vaultwarden is zero-knowledge, so the master password must still decrypt the vault after any login, and SSO only added a dependency on Pocket ID (see the comment in `compose.yaml`). The notes below are what was tried.

- OpenID Connect SSO Settings:
  - Enabled: checked
  - Configure Client ID, Secret, and Callback URL with PocketID
  - Authorization request scopes: `openid email profile`

> **Warning:** PocketID cannot be linked to an existing Vaultwarden account — it interprets this as an account hijacking attempt. Went down this route for many hours before deciding to just wait until Vaultwarden officially supports passkeys natively (passkey-native SSO support is pending in a future release).
