---
tags: [area/proxmox, type/manual]
reviewed: 2026-12-18
---

# Proxmox hosts by hand

Checked against the playbooks on 2026-12-18. Use these only when the playbooks can't run; otherwise `ansible/playbooks/proxmox/certificates` and `ansible/playbooks/proxmox/sso` do the same and keep it in git. How the hosts run: [README.md](README.md).

## Certificate

1. Datacenter, ACME: an account (Let's Encrypt production); Challenge Plugins, Add: `cloudflare`, DNS API Cloudflare, `CF_Token=` a token with Zone, DNS, Edit on hughboi.cc.
2. The node, System, Certificates, ACME: domain `pve-srv-N.hughboi.cc`, challenge `cloudflare`, Order Certificates Now.

## Pocket ID login

1. Pocket ID admin, OIDC Clients, Add: name `Proxmox VE`, callbacks `https://pve-srv-N.hughboi.cc:8006` and `https://pve-srv-N.hughboi.cc` for every host, group `admin` (the OIDC scopes must include `groups`, or the login says Unauthorized). Copy the client ID and secret.
2. Datacenter, Permissions, Realms, Add, OpenID Connect Server: realm `Pocket` (the name the playbook expects), issuer `https://pocket.hughboi.cc`, the client ID and key, username claim `username`, scopes `openid email profile`, Autocreate on, Default on.
3. Log out and log in once with realm Pocket: it creates `Hughboi@Pocket` and shows no permissions yet.
4. Log in as `root@pam`; Datacenter, Permissions, Add, User Permission: path `/`, user `Hughboi@Pocket`, role PVEAdmin (or Administrator).

On the mini-PC cluster a realm set on one member applies to all three.
