---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Proxmox hosts

Running the hypervisors day to day. Two installations: **pve-srv-1**, standalone, with every server VM; and the mini-PC cluster **pve-srv-2/3/4** (`homelab`), which hosts the Talos VMs. Installing a host and building VMs: [provisioning](../provisioning/README.md). Per-host hardware (cards, MACs): [the inventory](../../1-networking/Unifi/Assignments/Inventory/pve-srv-1.md).

| Page | What |
|---|---|
| [Virtual Interfaces.md](Virtual%20Interfaces.md) | Bridges, VLAN sub-interfaces, MTU per host |
| [Corosync.md](Corosync.md) | The mini-PC cluster's links and quorum; why no QDevice |
| [quorum.md](quorum.md) | How quorum votes and a QDevice work (background) |
| [cluster-decommission.md](cluster-decommission.md) | Break-glass: turn a cluster member back into a standalone host |
| [Root-Password.md](Root-Password.md) | Change root's password on every host and in the install answers, one playbook |
| [cloud-init/](cloud-init/README.md) | What cloud-init sets on a cloned VM |
| [gpu-passthrough/](gpu-passthrough/README.md) | IOMMU and PCI passthrough; [the options](gpu-passthrough/options.md) (passthrough, SR-IOV, GVT-g) |
| [vm-disk-expansion/](vm-disk-expansion/README.md) | Grow a VM's disk and filesystem |
| [MANUAL.md](MANUAL.md) | Certificates and Pocket ID login by hand, for when the playbooks can't run |

## Configured from git

Every host setting that matters is a playbook (Semaphore template of the same name) or a file applied by a script:

| What | Where |
|---|---|
| Repositories and updates | `ansible/playbooks/proxmox/repos` (one host at a time, reboot only with `-e pve_reboot=true`); the mini PCs under Talos: `talos/lab/scripts/host-update.sh` from the Mac, which keeps the cluster and Longhorn healthy between hosts |
| Notifications: everything to ntfy `proxmox`, errors also to Discord | `ansible/playbooks/proxmox/notifications` ([Notifications.md](../../Notifications.md)); only the Discord webhook stays on the hosts |
| Certificate per host (Let's Encrypt, DNS-01 through Cloudflare) and the UI on port 443 | `ansible/playbooks/proxmox/certificates`, `ansible/playbooks/proxmox/ui-port-443` ([Certificates](../../5-security/Certificates.md)) |
| Pocket ID login (realm `Pocket`, the default) on both installations | `ansible/playbooks/proxmox/sso`; quarterly with `rotate=true` for a new client secret |
| Backups to PBS: storage, token, jobs | `ansible/playbooks/proxmox/pbs-storage`, `proxmox/backup-jobs.json` (applied on merge) ([PBS](../../4-storage/PBS/README.md)) |
| VM start and shutdown order | `ansible/playbooks/proxmox/vm-startup-order` from `pve_vm_startup` in `ansible/inventories/host_vars/pve-srv-1.yaml` |
| No subscription popup, node exporter, temperatures, Tailscale, the automation key's `from=` | `ansible/playbooks/proxmox/no-nag`, `node-exporter`, `thermal`, `tailscale`, `automation-key` |
| SSH by key, root TOTP checked hourly | `ansible/playbooks/ubuntu/ssh-baseline`; drift check `root-tfa` |

## Sign-in

Open a host by name, https://pve-srv-1.hughboi.cc (or `:8006`): by address the certificate doesn't match and Pocket ID refuses the login, because it only sends you back to the callback addresses registered on its client (the host names, with and without `:8006`). Realm `Pocket` is the default; `Hughboi@Pocket` has PVEAdmin on `/` (everything except users, permissions and some system settings). When Pocket ID (on the auth VM, itself a VM on pve-srv-1) is down: `root`, realm Linux PAM, with its TOTP. If the login says *record not found*, the realm points at a client that no longer exists: run the `proxmox-sso` template.

## VM start and shutdown order (pve-srv-1)

Proxmox starts VMs in `order`, waiting `up` seconds after each, and stops them in reverse, giving each `down` seconds. From `host_vars/pve-srv-1.yaml` (2026-12-18):

| Order | VMs | Why |
|---|---|---|
| 1 | tailscale-gateway (1000) | Remote access first after a power cut |
| 2 | truenas (105), 90 s | NFS for the others; ZFS import takes time; stops last |
| 3 | athena (108) | DNS, Gitea, Semaphore: everything uses them |
| 4 | dock-prod (110), monitor (112), auth (116), edge (114), unifi (113) | Need DNS; monitor comes up with the rest so it sees them start |
| 5 | pbs (106) | Nothing depends on it |
| 6 | runner (111) | CI only |

The torrent VM is not in the list (it doesn't start by itself). The mini-PC cluster: control planes order 1, workers order 2; workers stop first. A VM being backed up is locked, so the playbook fails for it until the backup ends; run it again.

## Things to know

- **Snapshot before a risky change:** `ansible/playbooks/proxmox/snapshot-all-vms`; the weekly `snapshot-prune` deletes `ansible-*` snapshots older than 7 days.
- **Interrupted package installs:** a host can carry packages unpacked but never configured (pve-srv-1 once had `proxmox-ve`, `pve-manager` and others stuck across 7 kernels; `apt` then says to run `dpkg --configure -a`). Check the host is healthy first (`systemctl is-active pveproxy pvedaemon pve-cluster`, `qm list`), then run it. A GRUB "removable bootloader" warning afterwards: `echo 'grub-efi-amd64 grub2/force_efi_extra_removable boolean true' | debconf-set-selections -v -u && apt install --reinstall grub-efi-amd64`.
- **Wake-on-LAN:** `ethtool -s <card> wol g`, kept with a `post-up` line in `/etc/network/interfaces`; send with `wakeonlan <MAC>` from a host on the same network (magic packets don't cross subnets).
- **PCI passthrough** needs IOMMU on in the BIOS and in Proxmox and a `q35` VM: [gpu-passthrough](gpu-passthrough/README.md).
- **Windows VMs:** the right OS type, the VirtIO drivers ISO, a TPM.
