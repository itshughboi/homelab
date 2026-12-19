---
tags: [area/storage, type/manual]
reviewed: 2026-12-18
---

# PBS by hand

Checked against the playbooks on 2026-12-18. Use these only when the playbook can't run (Semaphore down, Athena lost); otherwise run the playbook named in each section, which does the same and keeps it in git. How PBS runs: [README.md](README.md).

## No-subscription popup

What `ansible/playbooks/proxmox/no-nag/` does. PBS web UI, Administration, Shell (as root), paste:

```sh
cat > /etc/apt/apt.conf.d/no-nag-script <<'EOF'
DPkg::Post-Invoke { "if [ -s /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js ] && ! grep -q -F 'NoMoreNagging' /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js; then echo 'Removing subscription notice from the UI...'; sed -i '/data\.status/{s/\!//;s/active/NoMoreNagging/}' /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js; fi"; };
EOF
apt-get install --reinstall -y proxmox-widget-toolkit
grep -c NoMoreNagging /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js   # expect 2
systemctl restart proxmox-backup-proxy
```

Then reload the page with the cache bypassed (Cmd-Shift-R). It changes only the two "status is not active" checks (verified on toolkit 5.2.6). The same lines work on a Proxmox VE host (restart `pveproxy` there). To undo: `rm /etc/apt/apt.conf.d/no-nag-script && apt-get install --reinstall -y proxmox-widget-toolkit`.

## Pocket ID login

What `ansible/playbooks/backup/pbs-sso/` does.

1. Pocket ID admin, OIDC Clients, Add: name `Proxmox Backup Server`, callback URLs `https://pbs.hughboi.cc` and `https://pbs.hughboi.cc:8007`, group `admin`. Keep the page with the client ID and secret open.
2. PBS, Administration, Shell, paste. It asks for the ID, then the secret (hidden), so the secret never lands in the shell history:

   ```sh
   read -rp "Pocket ID client ID: " CID; read -rsp "Pocket ID client secret: " CSEC; echo
   proxmox-backup-manager openid create Pocket --issuer-url https://pocket.hughboi.cc \
     --client-id "$CID" --client-key "$CSEC" --username-claim username --autocreate true
   unset CSEC
   proxmox-backup-manager user create Hughboi@Pocket
   proxmox-backup-manager acl update / Admin --auth-id Hughboi@Pocket
   ```

3. Log out, open https://pbs.hughboi.cc, realm Pocket, sign in with your passkey.

The user ID must match what Proxmox VE got from the same claim (`Hughboi@Pocket`); if the first login creates a different name, give that one the ACL and delete the pre-created user.
