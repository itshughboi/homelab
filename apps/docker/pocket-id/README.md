---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# Pocket ID

Single sign-on with passkeys: `https://pocket.hughboi.cc`, on the auth VM (`10.10.10.16:1411`, routed by the edge VM's Traefik). Apps that support OIDC log in through it; in the cluster, oauth2-proxy puts it in front of the ones that don't. By hand (first setup, a client, Proxmox, SMTP): [MANUAL.md](MANUAL.md).

## Use it

- **A new app's login:** `scripts/pocket-id-client.sh` creates (or reuses) the OIDC client in Pocket ID and writes its ID and secret into that service's `.env.sops`.
- **Proxmox VE and PBS:** done by playbooks, both installations: `ansible/playbooks/proxmox/sso` (template `proxmox-sso`, realm `Pocket`) and `ansible/playbooks/backup/pbs-sso` (template `pbs-sso`). Both rotate their client secret quarterly (`ansible/semaphore/scheduled-jobs.tsv`).
- **Deploy:** a merge that changes this folder deploys it (`docker/sops-deploy`). `ENCRYPTION_KEY` in `.env.sops` encrypts the database; without it a backup is useless.

## Backups

Every 15 minutes the database (users, passkeys, OIDC clients, keys) is snapshotted, encrypted, test-restored and copied to Athena: [ansible/playbooks/docker/pocket-id-backup](../../../ansible/playbooks/docker/pocket-id-backup/README.md).

## Gotchas

- **After any change to the `volumes:` line in `compose.yaml`, check the database is on the host:** `ls -la /home/hughboi/data/pocket_id/data/` on the auth VM must show `pocket-id.db`. A typo there once kept it inside the container for months ([what happened](../../../docs/incidents/2026-07-15-pocket-id-database-not-on-host.md)).
- **Email doesn't work:** the SMTP settings point at Mailrise (`10.10.10.10:8025`), which is retired (`apps/docker/_sunset/mailrise/`). Logins don't need email; account recovery by email does.
- Who may log in to Proxmox, with which role, is the `pve_users` list in `ansible/playbooks/proxmox/sso/main.yaml`: add a person there and run the template, which creates the user and grants the role. (By hand, a person has to sign in once before root can grant a role: MANUAL.md.)
