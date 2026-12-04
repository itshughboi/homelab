# Proxmox Backup Server (PBS)

PBS runs as a **VM** (ID 106) on pve-srv-1 — *not* an LXC. It **owns its disks directly**:
two 8 TB HDDs are passed through from the host and PBS builds a **local ZFS** datastore on them
(PBS prefers to own its storage rather than back onto NFS). Backups are meant to go **off-site to
the Synology**: that part is **not working** (see § 7). There is no TrueNAS NFS datastore.

- **Built by hand from the PBS installer ISO** (an appliance, like TrueNAS; not Terraform, not Ansible). As built, checked 2026-11-29: Debian 12, PBS 3.4, VM 106 on pve-srv-1.
- **root is the only Linux account.** There is no `hughboi` user and no sudo. SSH takes root with a key only (the `ubuntu/ssh-baseline` playbook, `-l pbs`); the inventory logs in as root there.
- Addresses: `10.10.10.6` (Management; the UI is https://pbs.hughboi.cc, on port 443 or 8007, see § 9) and `10.10.40.6` (Storage, MTU 9000, not used by a datastore yet).

> [!NOTE] Why a VM with passed-through disks (not an LXC, not NFS)
> PBS wants to own its datastore for integrity (its own checksums + chunk store). A VM with
> raw-disk passthrough gives it that; an LXC or an NFS-backed datastore does not. Offsite
> resilience comes from replicating finished backups to the Synology, not from where the
> primary datastore lives.

---

## 1. Create the VM and install PBS (on pve-srv-1)

Download the PBS ISO to pve-srv-1 (`local` storage, ISO images), then create VM 106 on pve-srv-1. This is the VM as it runs today (`qm config 106`):

```sh
qm create 106 --name pbs --ostype l26 --cores 2 --cpu host --memory 8192 --balloon 0 \
  --scsihw virtio-scsi-single --scsi0 local-lvm:25,discard=on,iothread=1 \
  --net0 virtio,bridge=vmbr1,mtu=1500 \
  --net1 virtio,bridge=vmbr1,tag=40,mtu=9000,firewall=1 \
  --ide2 local:iso/proxmox-backup-server_3.3-1.iso,media=cdrom \
  --boot 'order=scsi0;net0' --onboot 1 --startup order=5,down=120
```

Use the ISO file name you downloaded (a newer one is fine). Do not attach the two 8 TB disks yet: with only the 25 GB disk present the installer cannot pick the wrong target.

Start the VM, open its console and run the installer: target disk the 25 GB one (ext4), management address `10.10.10.6/24`, gateway `10.10.10.254`, a root password (Vaultwarden). After the first boot, give the second network card `10.10.40.6/24` with MTU 9000 and no gateway (*Configuration → Network Interfaces*).

Then the SSH baseline, from the Mac (once: `ssh-copy-id -i ~/.ssh/homelab-mac_id_ed25519.pub root@10.10.10.6`):

```sh
cd ansible
ansible-playbook playbooks/ubuntu/ssh-baseline/main.yaml -l pbs -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
```

## 2. The 2× 8 TB HDDs and the datastore

Pass the disks through, on pve-srv-1 (confirm the IDs with `ls -l /dev/disk/by-id/` first; always by-id, never `/dev/sdX`):

```sh
qm set 106 --scsi1 /dev/disk/by-id/ata-ST8000DM004-2U9188_ZR15MQS4
qm set 106 --scsi2 /dev/disk/by-id/ata-ST8000DM004-2U9188_ZR15JMEQ
```

**New disks:** in PBS, `Administration → Storage / Disks → ZFS → Create ZFS`: name **`zfs-backups`**, both disks, RAID level **mirror**, compression **LZ4**, check **Add as Datastore**.

**The disks survived and still hold the backups** (a rebuild of pve-srv-1 or of the PBS VM): do not create anything. In the PBS shell, import the pool and add the existing datastore back; the snapshots are still in it.

```sh
zpool import -f zfs-backups
zfs mount -a
proxmox-backup-manager datastore create zfs-backups /mnt/datastore/zfs-backups --reuse-datastore true
```

> [!NOTE]
> The import path has not been needed yet, so it is untested here. If the PBS version refuses `--reuse-datastore`, add the datastore in the UI and tick *Reuse existing datastore*.

## 3. Repos + updates

`Administration → Repositories` → disable enterprise, add **No-Subscription** → `Administration → Updates` → Refresh, then Upgrade. The subscription popup: § 10.

## 4. Notifications — ntfy

Set from git by the last play of `ansible/playbooks/proxmox/notifications/` (`files/pbs-notifications.cfg`): everything except successful prune jobs goes to the ntfy topic `pbs` (`https://ntfy.hughboi.cc/pbs`), errors also to Discord, and the built-in mail to root is off. To look at it in the UI: `Configuration → Notifications`. *(Gotify and Mailrise are retired.)*

## 5. Add PBS to Proxmox VE

The `proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`) does this on both Proxmox installations (`--check` only shows what it would do; a new token is made only where one is needed, or with `-e rotate=true`, which the scheduled jobs do every quarter). Each installation logs in to PBS with a token of its own that can write new backups and read back its own, and nothing else (role DatastoreBackup):

| Installation | PBS token | Writes to |
| --- | --- | --- |
| pve-srv-1 | `pve-srv-1@pbs!pve-<date>` | the top level of `zfs-backups` |
| mini-PC cluster (pve-srv-2/3/4) | `pve-minipc@pbs!pve-<date>` | the namespace `talos` |

A token's name is `pve-` and the time it was made (UTC, `YYYYMMDDHHMM`), so the name says how old it is. A new token is made next to the old one; the storage switches to it (Proxmox checks the login before saving, so a bad token is refused and the old one stays); the backup groups are handed to it with PBS's change-owner; only then is the old token deleted. A failed run leaves the working login in place.

The storage it creates, as *Datacenter → Storage* shows it:

```
ID:          pbs
Server:      pbs.hughboi.cc     ← by name, no fingerprint (see note)
Username:    pve-srv-1@pbs!pve-202612012245  ← the installation's own token
Datastore:   zfs-backups        (namespace talos on the mini-PC cluster)
```

> [!NOTE] By name, without a fingerprint
> Proxmox VE checks PBS's Let's Encrypt certificate like a browser does (§ 9); a pinned fingerprint would break the backups at every renewal. Every Proxmox host has `10.10.10.6 pbs.hughboi.cc` in `/etc/hosts` (`ansible/playbooks/backup/pbs-certificate/`), so backups do not depend on DNS. The hypervisor hosts only have a VLAN 10 address, so backup data flows over VLAN 10 at MTU 1500.

> [!IMPORTANT] Tokens + encryption
> Neither token can delete or prune, so a Proxmox host that is taken over cannot wipe its backups; how long backups are kept is PBS's own job (§ 6). A token's secret lives only in `/etc/pve/priv/storage/pbs.pw` on the Proxmox side; running `--apply` again makes a new one. The old `synology-pbs` storage on pve-srv-1 is not touched by the script. Backups are **not encrypted** yet.

## 6. Backup schedule + jobs

`Datacenter → Backup → Add`, **snapshot** mode (no downtime), notification mode *notification
system* (results go to ntfy, errors also to Discord: [Notifications.md](../../Notifications.md)).
The jobs are in git, `proxmox/backup-jobs.json`, compared and applied with `scripts/pve-backup-jobs.sh`. Current jobs: Athena + dock-prod daily 04:30 and the Tailscale gateway weekly (Sunday 05:30) on pve-srv-1; the six Talos VMs daily 05:30 on the mini-PC cluster, into the namespace `talos`. The
full list is in [Backup-Recovery.md](../../Backup-Recovery.md).

> **Retention is configured on PBS only — not in Proxmox VE.** Set it once on the datastore.

Datastore jobs (on PBS):

The jobs of `zfs-backups` are in git, `proxmox/pbs-jobs.json`, applied with `scripts/pbs-jobs.sh` (the `synology` datastore's jobs are not, they stay as they were):

| Job | Schedule |
| --- | --- |
| Verify | daily 07:00, skip already-verified, re-verify after 30 days |
| Prune | daily 08:30: `keep-top` (7 daily, 8 weekly, 12 monthly, 1 yearly) and `keep-talos` for the namespace `talos` (7 daily, 4 weekly) |
| GC | daily 09:00 |

## 7. Offsite to Synology

> [!WARNING] Not working: see the warning at the end of this section. Nothing reaches the Synology today.

Backups replicate offsite to the Synology, which stays on VLAN 10 (Management) — it's temporary
and going offsite, so **don't move it to VLAN 40**.

- Install the **Tailscale** package on the Synology (Package Center) *before* it leaves, and join
  the tailnet. PBS then targets the Synology's **Tailscale IP** (`100.x.x.x`), so jobs keep
  working regardless of where it physically lives.
- Do the **initial full sync while the Synology is still onsite** — a first full over a remote
  uplink is painfully slow.

Mount + datastore (on PBS):
```sh
mkdir /mnt/synology
# /etc/fstab — Synology NFS export
<synology-tailscale-ip>:/volume1/PBS-Replica /mnt/synology nfs vers=3,nouser,atime,auto,retrans=2,rw,dev,exec 0 0
```
Then add a datastore with **Backing Path** `/mnt/synology` (sync/replicate finished backups here).

> [!WARNING]
> **Broken as of 2026-10-22.** `/mnt/synology` isn't mounted on PBS, so the `synology` datastore
> fails with *unable to open chunk store at "/mnt/synology/.chunks"*. The Sunday 01:00 job that
> backs dock-prod (VM 110) up to `synology-pbs` failed on 2026-10-18; the same job to the local
> `zfs-backups` datastore is fine (269 snapshots). The Synology volume is also ~99.5 % full, so it
> can't take backups even when mounted. It also makes the Grafana PBS exporter report `pbs_up 0`.
> Fix (PBS shell): `findmnt /mnt/synology`, check the `/etc/fstab` line, `mount /mnt/synology`,
> then `ls /mnt/synology/.chunks | head`; free space on the Synology first. Or, if off-site
> PBS isn't wanted any more: remove the `synology` datastore in PBS and the `synology-pbs`
> storage + job in Proxmox VE.

## 8. Homepage widget

The Talos Homepage tile logs in with the read-only token `homepage@pbs!talos` (role Audit on `/`). `apps/kubernetes/talos/pbs-token.sh` creates the user and the token on PBS and writes the secret straight into SOPS (`--rotate` replaces it); commit the file it changes, then restart Homepage (`kubectl -n homepage rollout restart deploy/homepage`). The older `homepage@pam` user and its token are not used by anything in git.

Widget config: https://gethomepage.dev/widgets/services/proxmoxbackupserver/

## 9. Name + certificate

**https://pbs.hughboi.cc** is PBS itself, no longer a Traefik route (since 2026-11-30): BIND points `pbs` at `10.10.10.6`, PBS orders and renews its own Let's Encrypt certificate (DNS-01 through Cloudflare, set up by `ansible/playbooks/backup/pbs-certificate/`), and a firewall rule on PBS forwards port 443 to 8007 (`ansible/playbooks/proxmox/ui-port-443/`). The backup server's UI must not depend on a VM that it backs up. The whole picture: [Certificates.md](../../5-security/Certificates.md).

**https://pbs.hughboi.cc:8007 keeps working** if the forward is ever gone, and `https://10.10.10.6:8007` (certificate warning) if DNS is down too. Proxmox VE's storage entries use the name and check this certificate (§ 5).

## 10. No "No valid subscription" popup

The popup comes from one check in `proxmoxlib.js` (package `proxmox-widget-toolkit`). An apt hook
patches it after every package install/upgrade, so updates don't bring it back. PBS web UI →
**Administration → Shell** (as root), paste:

```sh
cat > /etc/apt/apt.conf.d/no-nag-script <<'EOF'
DPkg::Post-Invoke { "if [ -s /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js ] && ! grep -q -F 'NoMoreNagging' /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js; then echo 'Removing subscription notice from the UI...'; sed -i '/data\.status/{s/\!//;s/active/NoMoreNagging/}' /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js; fi"; };
EOF
apt-get install --reinstall -y proxmox-widget-toolkit
grep -c NoMoreNagging /usr/share/javascript/proxmox-widget-toolkit/proxmoxlib.js   # expect 2
systemctl restart proxmox-backup-proxy
```

Then reload the page with the cache bypassed (Cmd-Shift-R). It changes only the two
"status is not active" checks (verified on toolkit 5.2.6). **To undo:**
`rm /etc/apt/apt.conf.d/no-nag-script && apt-get install --reinstall -y proxmox-widget-toolkit`.
The same lines work on a Proxmox VE host.

## 11. Login with Pocket ID (SSO)

Same as Proxmox VE's `Pocket` realm. PBS sends you back to the address you opened, so register and
use **https://pbs.hughboi.cc**.

The playbook `ansible/playbooks/backup/pbs-sso/` does all of it (the run command is at the top of its `main.yaml`): the Pocket ID client "Proxmox Backup Server" for the group `admin`, the realm `Pocket` on PBS, and the user `Hughboi@Pocket` with the role Admin. The same by hand:

1. Pocket ID admin → *OIDC Clients → Add*: name `Proxmox Backup Server`, callback URLs `https://pbs.hughboi.cc` and `https://pbs.hughboi.cc:8007`.
   Keep the page with the client ID and secret open.
2. PBS → *Administration → Shell*, paste (it asks for the ID, then the secret, hidden, so the secret
   never lands in shell history):
   ```sh
   read -rp "Pocket ID client ID: " CID; read -rsp "Pocket ID client secret: " CSEC; echo
   proxmox-backup-manager openid create Pocket --issuer-url https://pocket.hughboi.cc \
     --client-id "$CID" --client-key "$CSEC" --username-claim username --autocreate true
   unset CSEC
   proxmox-backup-manager user create Hughboi@Pocket
   proxmox-backup-manager acl update / Admin --auth-id Hughboi@Pocket
   ```
3. Log out, open https://pbs.hughboi.cc, realm **Pocket**, log in with your passkey.

`root@pam` keeps working (pick realm *Linux PAM*) for when Pocket ID is down; it is the only password login on PBS. The userid must match
what Proxmox VE got from the same claim (`Hughboi@Pocket`); if the first login creates a different
name, give that one the ACL instead and delete the pre-created user.

---

## Testing restores (monthly)

> A backup you've never restored from is not a backup — it's a hope.

1. Restore a non-critical VM to a new temporary VM ID from PBS.
2. Confirm it boots and works.
3. Delete the test VM.
