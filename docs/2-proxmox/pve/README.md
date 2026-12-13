# Proxmox Host Operations

Day-to-day operation of the Proxmox hypervisor hosts. For **provisioning** (node install, VM
template, cluster formation, OpenTofu) see [provisioning/](../provisioning/README.md).
Per-node hardware (NICs / MACs) lives in the network inventory:
[Inventory/](../../1-networking/Unifi/Assignments/Inventory/) — not duplicated here.

| Doc | Contents |
| --- | --- |
| [Virtual Interfaces.md](Virtual%20Interfaces.md) | Bridges + VLAN sub-interfaces, MTU/jumbo frames per node |
| [Corosync.md](Corosync.md) | Cluster links/rings, quorum, no-QDevice decision |
| [Root-Password.md](Root-Password.md) | **Change the root password**: all hosts + the install password, one playbook |
| [cloud-init/](cloud-init/README.md) | What cloud-init sets on a cloned VM, GUI settings, SSH troubleshooting |
| [gpu-passthrough/](gpu-passthrough/README.md) | IOMMU + PCI passthrough |
| [vm-disk-expansion/](vm-disk-expansion/README.md) | Grow a VM disk + filesystem |

---

## Notifications

Proxmox sends **everything** (including backup-job results) to ntfy topic `/proxmox`, and
**errors** to Discord as well. The settings are in git and written to both installations by `ansible/playbooks/proxmox/notifications/` (the same playbook sets PBS, which reports to the topic `pbs`); only the Discord webhook secret stays on the hosts.
The targets, matchers and how to rebuild them by hand: [Notifications.md → Proxmox VE](../../Notifications.md).
No email: the backup jobs use notification mode *notification system*.

---

## Updates

Datacenter → Updates → **Refresh**, then **Upgrade** (must be root). Or via shell:

```sh
apt update && apt dist-upgrade
```

Reboot on a kernel update. Repo setup + fleet updates are automated:
`ansible/playbooks/proxmox/cluster-update/`.

---

## Cluster

pve-srv-1 runs on its own, on purpose; pve-srv-2/3/4 form their own cluster, `homelab`. Cluster formation
(USB install → Ansible network → join) is documented once, in
[provisioning/README.md → Proxmox Cluster](../provisioning/README.md#proxmox-cluster). Corosync
link/ring design and quorum live in [Corosync.md](Corosync.md).

---

## VM start and shutdown order

Proxmox starts VMs in `order`, waiting `up` seconds after each, and shuts them down in **reverse**
order, giving each `down` seconds before forcing it off. Set by
`ansible/playbooks/proxmox/vm-startup-order` from `pve_vm_startup` in each host's host_vars (UI:
VM → Options → Start/Shutdown order).

pve-srv-1 (2026-10-25):

| Order | VM | Up | Down | Why |
|---|---|---|---|---|
| 1 | tailscale-gateway (1000) | 10 s | 60 s | Remote access first after a power cut; depends on nothing |
| 2 | truenas (105) | 90 s | 300 s | dock-prod's NFS mounts come from it; ZFS import takes time; shut down last, after its clients |
| 3 | athena (108) | 45 s | 120 s | DNS (BIND), Gitea, Semaphore: everything uses them |
| 4 | dock-prod (110) | 45 s | 180 s | Needs TrueNAS + DNS; 180 s lets every container stop cleanly |
| 5 | pbs (106) | - | 120 s | Nothing depends on it; backups run at 04:30 |

The mini-PC cluster: control planes order 1 (30 s), workers order 2; workers stop first.

A VM that's being backed up is locked (`lock: backup`), so the playbook fails for it until the
backup finishes; re-run it afterwards.

## VM creation defaults

Full VM template/creation flow:
[provisioning/README.md → VM Template](../provisioning/README.md#vm-template). The host-level
hypervisor defaults that apply to any VM are documented there too, so they live in one place.

---

## Host Best Practices

1. **Repos:** set up the no-subscription repo, run updates/upgrades.
2. **Patching:** not automated yet. Planned (Roadmap 1.3): a monthly `cluster-update` run from
   Semaphore that reboots only when the kernel changed. Until then, run `cluster-update` by hand.
3. **Notifications:** ntfy + Discord webhook targets (see above).
4. **TLS cert:** Datacenter → ACME → register account → apply per node. See
   [Certificate + login](#certificate--login-pocket-id) below for how pve-srv-1 is set up.
5. **Backups:** add the PBS storage + backup jobs; set notification mode to "notification
   system" so jobs report via ntfy. Retention is managed on PBS itself.
6. **PCI passthrough:** enable IOMMU in BIOS **and** Proxmox; the VM must be **q35** (not
   i440fx). Full steps: [gpu-passthrough/](gpu-passthrough/README.md).
7. **Windows VMs:** set the correct OS type/version, upload the VirtIO drivers, add a TPM.
8. **Templates:** the Ubuntu template (ID 9026) is built and refreshed by OpenTofu (`opentofu/vms/template.tf`) — see provisioning VM Template.
9. **Wake-on-LAN:**
   ```sh
   ethtool enp4s0 | grep "Wake-on"     # confirm a 'g' is present
   ethtool -s enp4s0 wol g
   ```
   Persist in `/etc/network/interfaces`:
   ```
   post-up /usr/sbin/ethtool -s enp4s0 wol g
   ```
   Send the magic packet with `wakeonlan <MAC>` (`brew install wakeonlan`). Magic packets don't
   cross subnets — send from a host on the target network (or via subnet routing).

### Operational hygiene

- **ZFS scrubs:** monthly — `zpool scrub <pool>` (schedule it).
- **SMART monitoring:** `apt install smartmontools`; alert on failures (see [Dependency-Map](../../Dependency-Map.md) / monitoring).
- **Snapshot before major changes** — fast, cheap, and a lifesaver.
- **PBS backup schedules** at the datacenter level for every production VM.
- **Node placement:** pin VMs to preferred nodes via resource mapping / HA groups rather than
  random placement, so you control where workloads land after a failover.
- **Check for interrupted dpkg state before installing anything new:** `apt install` can fail
  with `dpkg was interrupted, you must manually run 'dpkg --configure -a'` on a host that's
  accumulated updates without ever fully completing configuration (found on pve-srv-1, which
  had core packages — `proxmox-ve`, `pve-manager`, `grub-efi-amd64`, `lvm2`, more — stuck
  unpacked-but-unconfigured across 7 kernel versions). Before running the fix on a live host,
  verify it's actually healthy first: `systemctl is-active pveproxy pvedaemon pve-cluster
  corosync`, `qm list`, `pvecm status`. Only run `dpkg --configure -a` once you've confirmed
  nothing is actually broken — it's usually safe, but a live host running production VMs
  deserves that check first. It may also surface a GRUB "removable bootloader" warning at the
  end; fix with `echo 'grub-efi-amd64 grub2/force_efi_extra_removable boolean true' |
  debconf-set-selections -v -u && apt install --reinstall grub-efi-amd64`.

---

## Certificate + login (Pocket ID)

State on **pve-srv-1** (checked 2026-10-22; the mini-PC cluster follows below):

| | |
|---|---|
| **URL** | **https://pve-srv-1.hughboi.cc:8006** (also without the port: the host forwards 443 to 8006, `ansible/playbooks/proxmox/ui-port-443/`). Use the name: the IP works too, but shows a certificate warning and can't log in with Pocket ID |
| **Certificate** | Let's Encrypt, ordered and renewed by Proxmox itself (ACME account `Prod`, DNS plugin `cloudflare`, DNS-01, so the host doesn't need to be reachable from the internet). Valid until 2027-01-02, renews on its own. Not through Traefik on purpose: the hypervisor's UI mustn't depend on a VM running on it |
| **Login realm** | `Pocket` (OpenID Connect, issuer `https://pocket.hughboi.cc`, username claim `username`, auto-create users), **default realm** on the login screen. Your user `Hughboi@Pocket` has **PVEAdmin** on `/` |
| **Fallback** | If Pocket ID (on dock-prod, a VM on this host) is down: log in as `root`, realm *Linux PAM* (`root@pam`, the emergency login). There are no other password users |

**Why the name matters for login:** Proxmox tells Pocket ID to send you back to the address you
opened (`redirect_uri`). Pocket ID only accepts the callback URLs registered on its client, which
are the host names, with and without `:8006` (`https://pve-srv-1.hughboi.cc:8006`, `https://pve-srv-1.hughboi.cc`).

**PVEAdmin vs Administrator:** PVEAdmin can do everything except change users, permissions and
some system settings. For those, log in as `root@pam`, or grant Administrator
to `Hughboi@Pocket` in *Datacenter → Permissions*.

**The mini-PC cluster (pve-srv-2/3/4)** is a separate Proxmox installation, so it has its own copy of both, set up by script from pve-srv-1's settings (2026-11-28):

- **Login:** the `proxmox/sso` playbook (template `proxmox-sso`) sets the `Pocket` realm on pve-srv-1 and on the cluster in one run (same Pocket ID client and secret on both; a run rotates the secret, so it always does both), and copies the realm's users and permissions. A realm set on one cluster member applies to all three.
- **Certificates:** `ansible/playbooks/proxmox/certificates` (Semaphore template `proxmox-certificates`) registers each installation's ACME account, adds the `cloudflare` DNS plugin with Proxmox's own token from `ansible/playbooks/proxmox/baseline-secrets.sops.yaml`, and orders a certificate for each host (`pve-srv-N.hughboi.cc`) that has none valid for 20 more days. A host that was switched off is done by running it again; `--check` only shows what it would do. Until 2026-12-01 this was `scripts/pve-acme.sh`.
- Open each host by its name (`https://pve-srv-4.hughboi.cc:8006`): by IP the certificate does not match and the Pocket ID login is refused.
- Another host later: add it to the inventory group `pve` (the certificates playbook covers every host there) and its callback address to the Pocket ID client "Proxmox VE", then run the certificates and SSO playbooks.

**Pocket ID client (from code):** the `proxmox/sso` playbook (template `proxmox-sso`) creates or reuses the Pocket ID client
"Proxmox VE" (callbacks for pve-srv-1..4, only the `admin` group), gives it a new secret and sets
client ID + secret on the `Pocket` realm over SSH, then checks the realm points at it. Run it again
any time the login says *record not found* (the realm points at a client that no longer exists,
as happened 2026-10-22) or to rotate the secret.

**Rebuild by hand:**
1. *Datacenter → ACME*: account (Let's Encrypt production, your email); *Challenge Plugins → Add*:
   `cloudflare`, DNS API Cloudflare, `CF_Token=` a token with *Zone → DNS → Edit* on hughboi.cc.
2. *Node → System → Certificates → ACME*: domain `pve-srv-1.hughboi.cc`, challenge `cloudflare`,
   *Order Certificates Now*.
3. Pocket ID admin → *OIDC Clients → Add*: name `Proxmox VE`, callbacks
   `https://pve-srv-1.hughboi.cc:8006` and `https://pve-srv-1.hughboi.cc`. Copy the client ID + secret.
4. *Datacenter → Permissions → Realms → Add → OpenID Connect*: realm `Pocket`, issuer
   `https://pocket.hughboi.cc`, client ID/key from step 3, username claim `username`,
   autocreate on, default on.
5. Log in once with Pocket ID (creates `Hughboi@Pocket`), then as root/pam give it a role:
   *Datacenter → Permissions → Add → User Permission*, path `/`, role PVEAdmin (or Administrator).

