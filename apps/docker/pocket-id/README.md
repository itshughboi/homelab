### Initial Setup
1. Go to https://pocket.hughboi.cc/setup for initial setup

> [!WARNING]
> **Verify the bind mount is actually landing on the host after any compose change.**
> Production ran for months (since April 2026) with a broken mount — a stray trailing `"` in
> `compose.yaml`'s volumes line meant the container's real database (`pocket-id.db`) was writing
> to its own ephemeral layer, not the bind-mounted host path at all. `docker restart` preserves
> that layer so nothing looked wrong day-to-day, but a `docker compose down`+`up` (any normal
> redeploy) would have destroyed the entire SSO database with zero warning. Caught and fixed
> during the SOPS migration (commit `6b1daf6`) — real data was rescued via `docker cp
> pocket-id:/app/data ...` before the fix landed. If you ever touch this compose file's
> `volumes:` line again: after redeploying, confirm real files exist at
> `/home/hughboi/data/pocket_id/data/` on the **host** (not just inside the container) —
> `ls -la /home/hughboi/data/pocket_id/data/` should show `pocket-id.db`.

### App Connection
1. Go to **Settings** -> **Administration** -> **OIDC Clients** -> **Add OIDC Client**
2. Give it a name and put the **Client Launch URL** to be the URL of the FQDN App. Hit save
3. After saving you will be given the Client ID, Client Secret.
4. Click 'Show more details' below the Client Secret to get all of the URL's for issuer, authorization, token, logout, etc. Everything you need for OIDC will be in the more details

### Passkeys
- Upon initial setup you will be asked to setup a Passkey. You can setup either a Passkey within Bitwarden, Touch ID on Macbook, or a Yubikey.
- To add additional passkeys go to **Settings** -> **My Account** -> **Passkeys** -> **Add Passkey**

<br> <br>

### 🔐 Proxmox OIDC Integration with Pocket ID

Use these settings to enable Single Sign-On (SSO) and Passkey support for Proxmox VE via Pocket ID. Both Proxmox installations are set up this way today by the `proxmox/sso` playbook (template `proxmox-sso`) (client "Proxmox VE", realm `Pocket`, callback addresses are the `pve-srv-N.hughboi.cc` names); the steps below are the manual equivalent.

#### 1. Pocket ID Configuration
* **Create Application:** Use the OIDC template in Pocket.
* **Client Launch URL:** `https://<YOUR-IP-OR-FQDN>:8006`
* **Allowed User Groups:** > ⚠️ **Note:** If you get an "Unauthorized" error, ensure your OIDC Scopes include `groups`. If issues persist, remove restrictions here and manage access via Proxmox permissions.

#### 2. Proxmox Realm Setup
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

#### 3. The Provisioning Process
Because Proxmox cannot "pre-sync" users from Pocket, you must follow this two-step process to establish the account and permissions:

#### Step A: The Initial Handshake (User Creation)
1. Logout of Proxmox.
2. On the login screen, change the **Realm** to `pocket`.
3. Sign in using your Passkey/Pocket credentials.
4. **Expected Result:** You will log in but see "No Permission" or an empty dashboard. This is normal; Proxmox has now successfully created the user entry in its database.

#### Step B: Granting Permissions
1. Sign out and sign back in using the **root@pam** (local admin) account.
2. Navigate to **Datacenter -> Permissions**.
3. Click **Add -> User Permission**.
4. Set **Path** to `/` (or specific resource).
5. Select the newly created user (e.g., `hughboi@pocket`).
6. Set **Role** to `Administrator`.

---

**Now, you can log in exclusively through the Pocket realm with full access.**


<br>

### SMTP Setup

> Mailrise, the SMTP relay on `10.10.10.10:8025` that these settings point at, is retired (`apps/docker/_sunset/mailrise/`). Nothing in the repo listens on that port now, so email from Pocket ID does not work until it is pointed at another relay.

1. Email of admin account HAS to be **notify@mailrise.xyz**. That's how it determines source destination.
2. Go to **Settings** -> **Administration** -> **Application Configuration** -> **SMTP Configuration**

| Setting | Value |
| :--- | :--- |
| **SMTP Host** | 10.10.10.10 |
| **SMTP Port** | 8025 |
| **SMTP From** | *pocket@hughboi.cc* (anything) |
| **Client ID** | *From Pocket* |

## Backups

Every 15 minutes the database (users, passkeys, OIDC clients, keys) is snapshotted and copied to
Athena, and checked with a test restore daily. How it works and how to restore:
[ansible/playbooks/docker/pocket-id-backup](../../../ansible/playbooks/docker/pocket-id-backup/README.md).
The snapshot needs `ENCRYPTION_KEY` from this folder's `.env.sops` to be usable.
