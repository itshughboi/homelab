---
tags: [area/storage, type/readme]
reviewed: 2026-12-18
---

# Proxmox Backup Server (PBS)

PBS runs as a VM (106) on pve-srv-1, not an LXC. It owns its disks: two 8 TB HDDs are passed through from the host and PBS keeps a local ZFS datastore, `zfs-backups`, on them. There is no off-site copy yet (§ 7) and the backups are encrypted on the Proxmox hosts before they reach PBS (one key per installation, below).

- **Built by hand from the PBS installer ISO** (§ 1-3). As built, checked 2026-11-29: Debian 12, PBS 3.4. Building it from code instead (OpenTofu VM, unattended install) is written in `opentofu/pbs` and not applied yet (#337).
- **Configured from git** once it runs: notifications, the Proxmox storages and their tokens, the certificate, port 443, the login screen, Pocket ID login and the datastore jobs are playbooks and files (§ 4-11). By hand, if those can't run: [MANUAL.md](MANUAL.md).
- **root is the only Linux account.** There is no `hughboi` user and no sudo. SSH takes root with a key only (the `ubuntu/ssh-baseline` playbook, `-l pbs`); the inventory logs in as root there.
- Addresses: `10.10.10.6` (Management; the UI is https://pbs.hughboi.cc, on port 443 or 8007, see § 9) and `10.10.40.6` (Storage, MTU 9000, not used by a datastore yet).

> [!NOTE] Why a VM with passed-through disks (not an LXC, not NFS)
> PBS wants to own its datastore for integrity (its own checksums + chunk store). A VM with raw-disk passthrough gives it that; an LXC or an NFS-backed datastore does not. Offsite resilience comes from replicating finished backups to the Synology, not from where the primary datastore lives.

---

## 1. Create the VM and install PBS (on pve-srv-1)

Download the PBS ISO to pve-srv-1 (`local` storage, ISO images), then create VM 106 on pve-srv-1. This is the VM as it runs today (`qm config 106`):

```sh
qm create 106 --name pbs --ostype l26 --cores 2 --cpu host --memory 6144 --balloon 0 \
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

The `ansible/playbooks/proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`) does this on both Proxmox installations (`--check` only shows what it would do; a new token is made only where one is needed, or with `-e rotate=true`, which the scheduled jobs do every quarter). Each installation logs in to PBS with a token of its own that can write new backups and read back its own, and nothing else (role DatastoreBackup):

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
> Neither token can delete or prune, so a Proxmox host that is taken over cannot wipe its backups; how long backups are kept is PBS's own job (§ 6). A token's secret lives only in `/etc/pve/priv/storage/pbs.pw` on the Proxmox side; running `--apply` again makes a new one. The old `synology-pbs` storage on pve-srv-1 is not touched by the script. Every backup is **encrypted on the Proxmox host** (`--crypt-mode encrypt`): the key is the installation's own from `ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml`, set by the play "Backups to PBS are encrypted on the host" in `ansible/playbooks/proxmox/pbs-storage/main.yaml` (file `/etc/pve/priv/storage/pbs.enc`, fingerprint in `storage.cfg`, so a missing key fails the backup). PBS and anything it syncs to only hold ciphertext. A restore needs the key: a rebuilt host gets it back from that playbook. The owner's own copies (Vaultwarden and paper) come from `scripts/key-copies.sh`, checked with its `--check`; they were made before the encryption was turned on. Backups from before 2026-12-18 stay unencrypted until the prune jobs remove them.

## 6. Backup schedule + jobs

The backup jobs are Proxmox VE's (snapshot mode, no downtime; results to ntfy, errors also to Discord: [Notifications.md](../../Notifications.md)). They are in git, `proxmox/backup-jobs.json`, applied on merge through Semaphore (or `scripts/pve-backup-jobs.sh --apply`). Which VM is in which job is in that file and in [Backup-Recovery.md](../../Backup-Recovery.md); in short, every VM on pve-srv-1 except TrueNAS and PBS daily at 04:30 (the Tailscale gateway weekly), the six Talos VMs daily at 05:30 into the namespace `talos`.

How long backups are kept is set on PBS only, not in Proxmox VE. The datastore's jobs are in git, `proxmox/pbs-jobs.json`, applied with `scripts/pbs-jobs.sh`:

| Job | Schedule |
| --- | --- |
| Verify | daily 07:00, skip already-verified, re-verify after 30 days |
| Prune | daily 08:30: `keep-top` (7 daily, 8 weekly, 12 monthly, 1 yearly) and `keep-talos` for the namespace `talos` (7 daily, 4 weekly) |
| GC | daily 09:00 |

## 7. Off-site (none today)

> [!WARNING] Nothing leaves the house. Every backup is on pve-srv-1 (PBS) or TrueNAS, which is a VM on the same host. The plan: the Synology at the parents' house (#496), with PBS backups encrypted on the hosts (done 2026-12-18, #342) and the keys in SOPS and on paper, outside the lab.

What the next one has to get right, from the first attempt:

- The Synology joins the tailnet (its Tailscale package) **before** it leaves, and PBS reaches it by its Tailscale address, so the job doesn't care where it sits.
- The first full copy is made while it is still in the house; a first full over a home uplink takes days.
- PBS copies finished backups (a sync job to a second datastore), it doesn't write there directly; and the copy needs its own space limit, because the first one filled its share.

The first Synology datastore (2025, an NFS mount over Tailscale) filled the share and broke in October 2026; its jobs, the datastore with its data, the mount on PBS and the `synology-pbs` storage on pve-srv-1 were removed on 2026-12-11.

## 8. Homepage widget

The Talos Homepage tile logs in with the read-only token `homepage@pbs!talos` (role Audit on `/`). `apps/kubernetes/talos/pbs-token.sh` creates the user and the token on PBS and writes the secret straight into SOPS (`--rotate` replaces it); commit the file it changes, then restart Homepage (`kubectl -n homepage rollout restart deploy/homepage`). The older `homepage@pam` user and its token are not used by anything in git.

Widget config: https://gethomepage.dev/widgets/services/proxmoxbackupserver/

## 9. Name + certificate

**https://pbs.hughboi.cc** is PBS itself, no longer a Traefik route (since 2026-11-30): BIND points `pbs` at `10.10.10.6`, PBS orders and renews its own Let's Encrypt certificate (DNS-01 through Cloudflare, set up by `ansible/playbooks/backup/pbs-certificate/`), and a firewall rule on PBS forwards port 443 to 8007 (`ansible/playbooks/proxmox/ui-port-443/`). The backup server's UI must not depend on a VM that it backs up. The whole picture: [Certificates.md](../../5-security/Certificates.md).

**https://pbs.hughboi.cc:8007 keeps working** if the forward is ever gone, and `https://10.10.10.6:8007` (certificate warning) if DNS is down too. Proxmox VE's storage entries use the name and check this certificate (§ 5).

## 10. No "No valid subscription" popup

The playbook `ansible/playbooks/proxmox/no-nag/` (template `proxmox-no-nag`) installs a small script and an apt hook on PBS and the Proxmox hosts: it patches the one check in `proxmoxlib.js` (package `proxmox-widget-toolkit`) and runs again after every package change, so updates don't bring the popup back. It fails loudly if Proxmox changes the code it patches. By hand: [MANUAL.md](MANUAL.md#no-subscription-popup).


## 11. Login with Pocket ID (SSO)

Same as Proxmox VE's `Pocket` realm. PBS sends you back to the address you opened, so register and use **https://pbs.hughboi.cc**.

The playbook `ansible/playbooks/backup/pbs-sso/` (template `pbs-sso`) does all of it: the Pocket ID client "Proxmox Backup Server" for the group `admin`, the realm `Pocket` on PBS (the login screen's default) and the user `Hughboi@Pocket` with the role Admin. The scheduled jobs run it with `rotate=true` every quarter for a new client secret. By hand: [MANUAL.md](MANUAL.md#pocket-id-login).

`root@pam` keeps working (pick realm *Linux PAM*) for when Pocket ID is down; it is the only password login on PBS. The userid must match what Proxmox VE got from the same claim (`Hughboi@Pocket`); if the first login creates a different name, give that one the ACL instead and delete the pre-created user.

## 12. Restore drill (weekly)

A backup that verifies but doesn't restore is found within a week: every Wednesday at 12:00, pve-srv-1 restores the newest backup of Athena to the scratch VM 9900, boots it with the network unplugged, waits for the guest agent and deletes it (`ansible/playbooks/backup/pbs-restore-drill/`). It reports as `restore-drill-pbs`: a failure is an urgent ntfy on `pbs`, no success in 8 days a critical alert. VM ID 9900 must stay free.
