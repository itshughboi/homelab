# 🔐 Proxmox OIDC Integration with Pocket ID

Use these settings to enable Single Sign-On (SSO) and Passkey support for Proxmox VE via Pocket ID.

This page is the setup by hand. Day to day it is scripted: the `proxmox/sso` playbook (template `proxmox-sso`) creates or reuses the Pocket ID client "Proxmox VE" and sets its ID and secret on the realm `Pocket` on pve-srv-1 and on the mini-PC cluster in one run. Current state and the reasons: [2-proxmox/pve/README](../2-proxmox/pve/README.md#certificate--login-pocket-id).

---

## 1. Pocket ID Configuration
* **Create Application:** Use the OIDC template in Pocket.
* **Client Launch URL:** `https://pve-srv-N.hughboi.cc:8006` (use the name, not the IP: the callback addresses registered on the client are the names, with and without the port, so a login started from an IP address is refused)
* **Allowed User Groups:** > ⚠️ **Note:** If you get an "Unauthorized" error, ensure your OIDC Scopes include `groups`. If issues persist, remove restrictions here and manage access via Proxmox permissions.

## 2. Proxmox Realm Setup
Go to **Datacenter -> Permissions -> Realms -> Add -> OpenID Connect Server**.

| Field                | Configuration                |
| :------------------- | :--------------------------- |
| **Issuer URL**       | `https://pocket.hughboi.cc`  |
| **Realm**            | `Pocket` (the name the script expects) |
| **Client ID**        | *From Pocket*                |
| **Client Key**       | *From Pocket*                |
| **Autocreate Users** | **Checked** ✅                |
| **Username Claim**   | `username`                   |
| **Scopes**           | `openid email profile`       |
|                      |                              |

## 3. The Provisioning Process
Because Proxmox cannot "pre-sync" users from Pocket, you must follow this two-step process to establish the account and permissions:

### Step A: The Initial Handshake (User Creation)
1. Logout of Proxmox.
2. On the login screen, change the **Realm** to `Pocket`.
3. Sign in using your Passkey/Pocket credentials.
4. **Expected Result:** You will log in but see "No Permission" or an empty dashboard. This is normal; Proxmox has now successfully created the user entry in its database.

### Step B: Granting Permissions
1. Sign out and sign back in using the **root@pam** (local admin) account.
2. Navigate to **Datacenter -> Permissions**.
3. Click **Add -> User Permission**.
4. Set **Path** to `/` (or specific resource).
5. Select the newly created user (e.g., `Hughboi@Pocket`).
6. Set **Role** to `Administrator` (on pve-srv-1 the user has `PVEAdmin`, see the pve README linked above).

---

**Now, you can log in exclusively through the Pocket realm with full access.**