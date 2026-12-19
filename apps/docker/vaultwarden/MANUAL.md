---
tags: [area/docker, type/manual]
---

# Vaultwarden by hand

Last checked against the automation: 2026-12-08. Today the timer makes and tests the backups and a merge deploys ([README.md](README.md)); these are the steps without that.

## For users

### 2FA

1. In the web app, go to Settings → Security.
2. Select Two-step login.
3. Under Passkey, hit Manage.
   - Add a name (e.g. `Yubikey - 1`)
   - Register at least two keys — ideally both YubiKeys.


### Device Sign In

After signing in on a primary device (app or browser), a second device can sign in without the master password:

1. Enter email, then select **Login with device** instead of entering your master password.
2. On your already-logged-in session, go to Settings → Account Security → Pending Login Requests and approve.

> **Note:** Device sign in only bypasses the first factor. If 2FA is enabled, you will still need your 2FA token or passkey.


### Passkey Sign On (Bitwarden only!)

> **Note:** Single-factor passkey login is not yet implemented in Vaultwarden. This section applies to Bitwarden accounts. Check your running version (`1.37.1` in `compose.yaml`) for current passkey support status. Bitwarden accounts support up to five passkeys per account.

To create a passkey for login:

1. In the web app, go to Settings → Security → Master password.
2. Under **Log in with passkey**, select **Turn on** (or **New passkey** if one already exists). You will be prompted for your master password.
3. Follow your browser's prompts to create a FIDO2 passkey using a biometric or PIN.
4. Enter a name for the passkey.
5. If your browser and authenticator are PRF-capable, **Use for vault encryption** will be checked by default — this allows the passkey to decrypt and unlock your vault. Uncheck if you do not want this behaviour.

To log in with a passkey:

1. On the login screen, select **Log in with passkey**.
2. Follow your browser's prompts to read the passkey.
3. If the passkey is set up for vault encryption, you are done — the vault will decrypt automatically. Otherwise, enter your master password or use another configured unlock method.

To unlock an already-logged-in vault, select **Unlock with Passkey** on the locked vault screen and follow your browser's prompts.


### Recovery Keys

Obtain via: Settings → Security → Two-step Login → View Recovery Code.

Store in at least three places:

1. Physical copy in a safe
2. Encrypted file on TrueNAS
3. iCloud Keychain
4. Paperless-ngx
5. *(Optional)* Emergency contact with a second email address — create the user first, then go to Settings → Emergency Access → Add emergency contact (Access Level: View or Takeover)

---


## Admin panel token

1. Set `ADMIN_TOKEN=` in your environment. Then exec into the container and run:
   ```sh
   /vaultwarden hash
   ```
2. Set a password and copy the resulting hashed string. Remove the surrounding single quotes.
   - If the hash contains any `$` signs, escape each one with another `$` (i.e. `$$`).
   - Check the container logs to confirm the hash is being accepted.
3. Navigate to https://vaultwarden.hughboi.cc/admin

## SMTP in the admin panel

Only needed to change the send address or to support emergency access requests (lets a takeover requestee email admins).

- Enabled: `true`
- Host: `smtp.fastmail.com`
- Secure SMTP: `starttls`
- Port: `587`
- From: Fastmail address
- Password: Fastmail App Password

---

## Backup

> **Warning:** These ad-hoc commands do not use the safe `sqlite3 .backup` method that the automated jobs use. If running manually, stop the container first to avoid a mid-write snapshot.

Stop Vaultwarden:
```sh
docker stop vaultwarden
```

**Unencrypted** — two equivalent variants seen in use:

Variant 1 — tar just the `data` subdirectory directly (no exclude needed):
```sh
tar -czf /home/hughboi/data/vaultwarden/backups/vaultwarden-$(date +%F).tar.gz \
  -C /home/hughboi/data/vaultwarden data
```

Variant 2 — tar the whole Vaultwarden directory, excluding the backups folder itself:
```sh
tar -czf /home/hughboi/data/vaultwarden/backups/vaultwarden-$(date +%F).tar.gz \
  --exclude='./backups' -C /home/hughboi/data/vaultwarden .
```

**Encrypted** — two equivalent variants seen in use:

Variant 1 — public key derived automatically from the private key file:
```sh
DATE=$(TZ="America/Denver" date +%F) \
  && TAR_FILE="/home/hughboi/data/vaultwarden/backups/vaultwarden-$DATE.tar.gz" \
  && ENC_FILE="$TAR_FILE.age" \
  && tar -czf "$TAR_FILE" -C /home/hughboi/data/vaultwarden data \
  && age -r $(age-keygen -y ~/.config/age/keys.txt) -o "$ENC_FILE" "$TAR_FILE" \
  && rm "$TAR_FILE"
```

Variant 2 — public key pasted in manually:
```sh
DATE=$(TZ="America/Denver" date +%F) \
  && TAR_FILE="/home/hughboi/data/vaultwarden/backups/vaultwarden-$DATE.tar.gz" \
  && ENC_FILE="$TAR_FILE.age" \
  && tar -czf "$TAR_FILE" --exclude='./backups' -C /home/hughboi/data/vaultwarden . \
  && age -r YOUR_PUBLIC_KEY_HERE -o "$ENC_FILE" "$TAR_FILE" \
  && rm "$TAR_FILE"
```

### Without stopping it

Take a consistent hot backup without stopping the container:
```sh
docker exec vaultwarden sqlite3 /data/db.sqlite3 ".backup '/data/db-backup.sqlite3'"
```

Then tar up `db-backup.sqlite3` instead of the live `db.sqlite3`.

### The age key

> Create `~/.config/age/` if it does not exist yet.

1. Install age:
   ```sh
   sudo apt install age
   ```
2. Generate a key:
   ```sh
   age-keygen -o ~/.config/age/keys.txt
   ```
3. Back up the private key to: Vaultwarden, iCloud, TrueNAS, and a printed physical copy.
4. Lock down permissions:
   ```sh
   chmod 600 ~/.config/age/keys.txt
   ```
5. Use your public key with `-r age1xxxxxxx`, or extract it automatically with `age-keygen -y ~/.config/age/keys.txt`.

## Move to the auth VM

Roadmap Phase 4, after Pocket ID (`apps/docker/pocket-id/MANUAL.md#move-to-the-auth-vm`, the same pattern). Everything goes from dock-prod to the auth VM (`10.10.10.16`) through Athena, never through the Mac. Vaultwarden is down from step 2 until the route is live in step 7, a few minutes; the apps keep working offline from their own copy. The dock-prod copy is stopped, never deleted, so going back is starting it and reverting the route.

**One command does all of it:** `apps/docker/vaultwarden/move-to-auth.sh`, on main, from the Mac. It runs the steps below in order, checks each, merges the PR of `auth-move-vaultwarden` at step 7 (after asking), and starts the dock-prod copy again if a step fails before the switch. The steps are here for reading and as the by-hand fallback.

Before: `auth-vaultwarden-prep` is merged (this file, the compose for the auth VM, its firewall entry, the auth VM in PBS), the Semaphore templates `published-ports-firewall` and `proxmox-jobs` have run since, and `auth-move-vaultwarden` is pushed with its PR open, not merged.

1. Run the `vaultwarden-backup` template in Semaphore: a fresh encrypted, test-restored archive on dock-prod.
2. Stop the backups and Vaultwarden on dock-prod (your sudo password on dock-prod):

```sh
ssh -t athena 'ssh -t dock-prod "sudo systemctl disable --now vaultwarden-backup.timer && docker stop vaultwarden"'
```

3. Copy the data and the archives straight from dock-prod to the auth VM, owners kept:

```sh
ssh athena 'ssh dock-prod "docker run --rm -v /home/hughboi/data/vaultwarden:/d:ro alpine tar -C /d -cf - data backups" | ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "docker run --rm -i -v /home/hughboi/data/vaultwarden:/d alpine tar -C /d -xpf -"'
```

4. The age key the backups test-restore with, from dock-prod to the auth VM (never printed, owner only):

```sh
ssh athena 'ssh dock-prod "cat ~/.config/age/keys.txt" | ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "install -d -m 700 ~/.config/age && umask 077 && cat > ~/.config/age/keys.txt"'
```

5. Check it arrived: `db.sqlite3` and the `backups` folder, with the same owners as on dock-prod, and the key file `-rw-------`:

```sh
ssh athena 'ssh -i ~/.ssh/homelab-athena_id_ed25519 hughboi@10.10.10.16 "ls -la /home/hughboi/data/vaultwarden /home/hughboi/data/vaultwarden/data; ls -l ~/.config/age/keys.txt"'
```

6. In Semaphore, run `sops-deploy` with Limit `auth` and service `vaultwarden`.
7. Merge `auth-move-vaultwarden` (the edge route, the backups on the auth VM, deploy on merge again). When the edge has pulled it, this answers 200:

```sh
curl -s -o /dev/null -w '%{http_code}\n' https://vaultwarden.hughboi.cc/alive
```

8. Sign in on the web vault and in one app, then run the `vaultwarden-backup` template again: it now installs the timer on the auth VM and makes and test-restores an archive there.

Going back: `docker start vaultwarden` on dock-prod, `sudo systemctl enable --now vaultwarden-backup.timer` there, and revert the merge of `auth-move-vaultwarden`.

## Restore

> Always test restores before you need them.

🚨 **Critical steps for any restore:**
1. Stop the container before touching any files.
2. Run `PRAGMA integrity_check;` on the restored DB — if the result is anything other than `ok`, do not proceed.
3. Run `chown -R 1000:1000` on the data directory — the container will fail to write without correct ownership.
4. Remove `.wal` and `.shm` files when wiping a corrupted data directory — leaving them causes corruption.

### From an archive

1. Stop Vaultwarden:
   ```sh
   docker stop vaultwarden
   ```

2. Preserve the broken data directory and create a fresh one:
   ```sh
   mv /home/hughboi/data/vaultwarden/data /home/hughboi/data/vaultwarden/data.broken.$(date +%F)
   mkdir -p /home/hughboi/data/vaultwarden/data
   ```

3. Decrypt the backup (cd into the backups directory first; point `-i` at your actual key file location):
   ```sh
   age -d -i ~/.config/age/keys.txt vaultwarden-YYYY-MM-DD.tar.gz.age > vaultwarden.tar.gz
   ```

4. Extract the archive:
   ```sh
   tar -xzf vaultwarden-YYYY-MM-DD.tar.gz -C /home/hughboi/data/vaultwarden
   ```

5. Only for archives made by the old n8n job (before 2026-10-25): promote the hot backup as the canonical database. Those archives contain both `db.sqlite3` (live at backup time, may have been mid-write) and `db-backup.sqlite3` (clean consistent snapshot). Archives from the current timer already have the consistent copy as `data/db.sqlite3`: skip this step for them. **For an old archive, always use the hot backup:**
   ```sh
   mv /home/hughboi/data/vaultwarden/data/db-backup.sqlite3 \
      /home/hughboi/data/vaultwarden/data/db.sqlite3
   ```

6. Set permissions if needed:
   ```sh
   chown -R 1000:1000 /home/hughboi/data/vaultwarden/data
   ```

7. Start Vaultwarden:
   ```sh
   docker start vaultwarden
   ```

### From restic

1. List snapshots:
   ```sh
   docker exec -it restic restic snapshots
   ```

2. Restore a specific snapshot:
   ```sh
   # Replace SNAPSHOT_ID with your actual ID (e.g. 36aa3445)
   docker exec -it restic restic restore SNAPSHOT_ID \
     --target /tmp-for-restore \
     --include /mnt/volumes/data/vaultwarden/data/db.sqlite3
   ```
   > Restic ignores `lchown` errors on NFS mounts — as long as the output says `Summary: Restored 1 files`, it worked.

3. Run an integrity check:
   ```sh
   sqlite3 /mnt/truenas/restic/tmp-for-restore/mnt/volumes/data/vaultwarden/data/db.sqlite3 \
     "PRAGMA integrity_check;"
   ```
   > If the output is anything other than `ok`, stop. Delete the temp file and repeat from step 2 with an older snapshot.

4. Wipe the corrupted directory and replace it:
   ```sh
   docker stop vaultwarden

   # Remove ALL files including .wal and .shm
   rm -rf /home/hughboi/data/vaultwarden/data/*

   # Move the verified DB into place
   cp /mnt/truenas/restic/tmp-for-restore/mnt/volumes/data/vaultwarden/data/db.sqlite3 \
     /home/hughboi/data/vaultwarden/data/

   # Restore config if present
   [ -f /mnt/truenas/restic/tmp-for-restore/mnt/volumes/data/vaultwarden/data/config.json ] \
     && cp /mnt/truenas/restic/tmp-for-restore/mnt/volumes/data/vaultwarden/data/config.json \
          /home/hughboi/data/vaultwarden/data/
   ```

5. Fix ownership and restart:
   ```sh
   chown -R 1000:1000 /home/hughboi/data/vaultwarden/data
   docker start vaultwarden
   ```

---
