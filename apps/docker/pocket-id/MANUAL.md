---
tags: [area/docker, type/manual]
reviewed: 2026-12-18
---

# Pocket ID by hand

Last checked against the automation: 2026-12-08. Clients for apps come from `scripts/pocket-id-client.sh` and Proxmox and PBS from playbooks ([README.md](README.md)); these are the same steps in the web UI.

## Initial Setup
1. Go to https://pocket.hughboi.cc/setup for initial setup



## App Connection
1. Go to **Settings** -> **Administration** -> **OIDC Clients** -> **Add OIDC Client**
2. Give it a name and put the **Client Launch URL** to be the URL of the FQDN App. Hit save
3. After saving you will be given the Client ID, Client Secret.
4. Click 'Show more details' below the Client Secret to get all of the URL's for issuer, authorization, token, logout, etc. Everything you need for OIDC will be in the more details

## Passkeys
- Upon initial setup you will be asked to setup a Passkey. You can setup either a Passkey within Bitwarden, Touch ID on Macbook, or a Yubikey.
- To add additional passkeys go to **Settings** -> **My Account** -> **Passkeys** -> **Add Passkey**



## Proxmox VE login through Pocket ID

Use these settings to enable Single Sign-On (SSO) and Passkey support for Proxmox VE via Pocket ID. Both Proxmox installations are set up this way today by the `ansible/playbooks/proxmox/sso` playbook (template `proxmox-sso`) (client "Proxmox VE", realm `Pocket`, callback addresses are the `pve-srv-N.hughboi.cc` names); the steps below are the manual equivalent.

### 1. Pocket ID Configuration
* **Create Application:** Use the OIDC template in Pocket.
* **Client Launch URL:** `https://<YOUR-IP-OR-FQDN>:8006`
* **Allowed User Groups:** > ⚠️ **Note:** If you get an "Unauthorized" error, ensure your OIDC Scopes include `groups`. If issues persist, remove restrictions here and manage access via Proxmox permissions.

### 2. Proxmox Realm Setup
Go to **Datacenter -> Permissions -> Realms -> Add -> OpenID Connect Server**.

| Field | Configuration |
| :--- | :--- |
| **Issuer URL** | `https://pocket.hughboi.cc` |
| **Realm** | `pocket` (or preferred name) |
| **Client ID** | *From Pocket* |
| **Client Key** | *From Pocket* |
| **Autocreate Users** | **Checked** ✅ |
| **Username Claim** | `username` |
| **Scopes** | `openid email profile` |

### 3. The Provisioning Process
Because Proxmox cannot "pre-sync" users from Pocket, you must follow this two-step process to establish the account and permissions:

### Step A: The Initial Handshake (User Creation)
1. Logout of Proxmox.
2. On the login screen, change the **Realm** to `pocket`.
3. Sign in using your Passkey/Pocket credentials.
4. **Expected Result:** You will log in but see "No Permission" or an empty dashboard. This is normal; Proxmox has now successfully created the user entry in its database.

### Step B: Granting Permissions
1. Sign out and sign back in using the **root@pam** (local admin) account.
2. Navigate to **Datacenter -> Permissions**.
3. Click **Add -> User Permission**.
4. Set **Path** to `/` (or specific resource).
5. Select the newly created user (e.g., `hughboi@pocket`).
6. Set **Role** to `Administrator`.

---

**Now, you can log in exclusively through the Pocket realm with full access.**



## Email

Pocket ID sends no email today: the relay it used (Mailrise on dock-prod) is retired, and nothing replaced it. Logins don't need email; to turn it back on, point Settings, Application Configuration, SMTP at a real relay and keep its password in `.env.sops`.

## Move to the auth VM

Done on 2026-12-15 (Roadmap Phase 4); kept as the pattern for the other moves. `accept-new` in step 3: Athena had never connected to the auth VM over plain ssh, and Ansible's connections don't add host keys: from dock-prod to the auth VM (`10.10.10.16`). Logins are down from step 2 until the route is live in step 6, a few minutes. The dock-prod copy is stopped, never deleted, so going back is starting it and reverting the route.

Before: `oauth2-proxy` runs on the auth VM (a merge deployed it), `published-ports-firewall` has run in Semaphore since auth's ports were listed, and the branch `auth-move-pocket-id` is pushed with its PR open, not merged.

1. Run the `pocket-id-backup` template in Semaphore, so the newest snapshot on Athena is from just now.
2. Stop the snapshots and Pocket ID on dock-prod (your sudo password on dock-prod):

```sh
ssh -t athena 'ssh -t dock-prod "sudo systemctl disable --now pocket-id-snapshot.timer && docker stop pocket-id"'
```

3. Copy the data straight from dock-prod to the auth VM through Athena, owners kept:

```sh
ssh athena 'ssh dock-prod "docker run --rm -v /home/hughboi/data/pocket_id:/d:ro alpine tar -C /d -cf - data" | ssh -o StrictHostKeyChecking=accept-new -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "docker run --rm -i -v /home/hughboi/data/pocket_id:/d alpine tar -C /d -xpf -"'
```

4. Check it arrived: `pocket-id.db` owned by hughboi.

```sh
ssh athena 'ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "ls -la /home/hughboi/data/pocket_id/data"'
```

5. In Semaphore, run `sops-deploy` with Limit `auth` and service `pocket-id`.
6. Merge `auth-move-pocket-id` (the edge route, the backups on the auth VM, deploy on merge again). When the edge has pulled it, this answers 200:

```sh
curl -s -o /dev/null -w '%{http_code}\n' https://pocket.hughboi.cc/.well-known/openid-configuration
```

7. Sign in to an app through Pocket ID, then run the `pocket-id-backup` template again: it now snapshots from the auth VM.

Going back: `docker start pocket-id` on dock-prod, `sudo systemctl enable --now pocket-id-snapshot.timer` there, and revert the merge of `auth-move-pocket-id`.
