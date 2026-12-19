---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# cloud-init on cloned VMs

**cloud-init** is a small tool inside the Ubuntu cloud image. On a VM's first boot it reads the settings Proxmox attaches as a virtual CD (the *cloud-init drive*) and applies them: user name, SSH keys, IP config. That's why a clone of template 9026 comes up ready to SSH into.

**Building the template** is documented once, in [provisioning/README.md → VM Template](../../provisioning/README.md#vm-template) (built by OpenTofu, `opentofu/vms/template.tf`). This page covers what to set on a VM and how to fix SSH when it doesn't work.

---

## Settings on the template or a clone (Proxmox GUI)

**Hardware**
1. Hard disk: turn on **SSD emulation** (lets the guest TRIM freed space).
2. Memory: turn **ballooning** off.

**Cloud-Init tab**
- User: **hughboi**
- SSH public keys: the `homelab-mac` key and the `homelab-athena` key (see [provisioning → SSH keys](../../provisioning/README.md#ssh-keys)).
- IP Config: **DHCP** on the template. Otherwise every clone gets the same IP. After a **Full Clone**, give the new VM a DHCP reservation in UniFi (or set a static IP on the clone) and record it in [MAC Reservations](../../../1-networking/Unifi/Assignments/MAC%20Reservations.md).

**Clone:** right-click the template → **Clone**, mode **Full Clone**.

Success looks like: the clone boots, shows its IP in *Summary* (needs the guest agent), and `ssh hughboi@<vm-ip>` logs in without a password.

---

## When SSH with a key doesn't work

1. Check the public key is in the VM's Cloud-Init tab (then *Regenerate Image* and reboot).
2. Watch what the client tries:
   ```sh
   ssh -vvv -i ~/.ssh/homelab-mac_id_ed25519 hughboi@<vm-ip>
   ```
3. On the VM console, check `sshd` settings:
   ```sh
   sudo grep -rn "PubkeyAuthentication\|AuthorizedKeysFile\|PasswordAuthentication" \
     /etc/ssh/sshd_config /etc/ssh/sshd_config.d/
   ```
   cloud-init writes its own override in `/etc/ssh/sshd_config.d/50-cloud-init.conf`; a setting there wins over `sshd_config`. Fix it there, then `sudo systemctl restart ssh`.
4. Permissions on the VM:
   ```sh
   chmod 700 ~/.ssh
   chmod 600 ~/.ssh/authorized_keys
   chown -R hughboi:hughboi ~/.ssh
   ```

Hardened SSH settings for Ubuntu hosts come from `ansible/playbooks/ubuntu/ssh-baseline` ([5-security](../../../5-security/index.md)).

### Adding a key by hand

```sh
ssh-keygen -t ed25519            # new key pair on your machine
ssh-copy-id hughboi@<vm-ip>      # copy the public key to the VM
```
