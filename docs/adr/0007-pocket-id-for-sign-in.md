---
tags: [area/security, type/decision]
reviewed: 2026-12-18
---

# 7. Pocket ID for sign-in

- **Status:** accepted
- **Date:** 2026 (Authentik retired before the k3s cluster it was meant for)

## Context

Every web UI needs a login, and separate passwords per app are both weak and tedious. Authentik was set up first: a full identity platform, heavy to run and to configure for one person.

## Decision

Pocket ID is the one OIDC provider: passkeys only, no passwords. Apps with OIDC (Proxmox, PBS, Gitea, Semaphore, Grafana, Argo CD) use it directly; apps without a login get oauth2-proxy in front. Vaultwarden deliberately keeps its own master password and second factor, so the vault doesn't depend on the sign-in it would be needed to recover. Pocket ID runs on the auth VM.

## Consequences

- One passkey signs in everywhere; the emergency logins (`root@pam` with TOTP) remain for when Pocket ID is down.
- Pocket ID's database is precious (users, passkeys, clients): snapshotted every 15 minutes and test-restored daily.
- Passkeys are bound to `pocket.hughboi.cc`: a recovery restores data behind the same name, it can't fail over to another.
