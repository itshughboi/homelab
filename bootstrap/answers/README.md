---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Answer files

One Proxmox auto-install answer file per node. The [answer server](../answer-server/README.md) serves them by MAC; [per-node-iso](../per-node-iso/README.md) bakes one into an ISO. Steps for using them: [the bootstrap runbook](../README.md).

| File | Host | IP | Disk | Management port | Served by the answer server |
|---|---|---|---|---|---|
| `pve-srv-1.toml` | pve-srv-1 (Ryzen, 96 GB) | 10.10.10.1 | `nvme0n1` | `enp42s0` (pinned) | **No**, on purpose: [per-node-iso](../per-node-iso/README.md) |
| `pve-srv-2.toml` | mini PC (HCAR5000-MI) | 10.10.10.2 | `nvme0n1` | `enp4s0`, MAC `c8:ff:bf:00:80:7d` (pinned) | Yes |
| `pve-srv-3.toml` | mini PC | 10.10.10.3 | `nvme0n1` | `enp4s0`, MAC `1c:83:41:40:ff:0c` (pinned) | Yes |
| `pve-srv-4.toml` | mini PC (HCAR5000-MI) | 10.10.10.4 | `sda` (SATA M.2, no NVMe) | `enp3s0`, MAC `c8:ff:bf:03:f3:51` (pinned) | Yes |
| `pbs-test.toml` | throwaway PBS VM 206 (10.10.10.206) on pve-srv-1 ([opentofu/pbs](../../opentofu/pbs/README.md)); a PBS installer ISO, not the Proxmox VE one | 10.10.10.7 | `sda` (the VM's 25 GB disk) | first card, MAC `bc:24:11:50:42:07` (set by OpenTofu) | Yes |

**Disk:** `disk-list = ["nvme0n1"]`, except pve-srv-4, which has no NVMe: its boot drive is a SATA M.2, so it uses `disk-list = ["sda"]` (its Longhorn disk is `sdb`). The mini PCs' 500 GB SATA disk is for Longhorn, and pve-srv-1's 8 TB HDDs and 4 TB SSDs hold PBS backups and data. A broad `filter.ID_TYPE = "disk"` would match those too.

**Management port:** required. With a static IP (`source = "from-answer"`) the installer fails with `no filter defined` unless `[network]` has a filter naming the port, and `validate-answer` doesn't catch a missing one.

## Check a file before using it

On any Proxmox host:

```sh
proxmox-auto-install-assistant validate-answer pve-srv-2.toml
```

All four passed with `proxmox-installer-common` 9.2.8 (2026-10-24).

## Format notes

Proven on `proxmox-auto-install-assistant` 9.2.x. Older examples and blog posts use names that no longer work:

| Use | Not | Notes |
|---|---|---|
| `fqdn` under `[global]` | `hostname` under `[network]` | Required |
| `mailto` | | Required in practice, although the wiki lists it as optional |
| `root-password-hashed` | `root-password` with a hash in it | `root-password` is the **plain** password: a hash there becomes the literal password. `root_password` (underscore) is deprecated |
| `root-ssh-keys` | `ssh_public_keys` | The latter is a hard parse error |
| `cidr` | `address` | Under `[network]` |
| `dns` (one string) | `dns_list` / `dns-list` | |
| `disk-list` | `disk_list` | `disk-list` and `filter` are mutually exclusive: set one |
| `filter.ID_NET_NAME_MAC = "*<mac>"` or `filter.ID_NET_NAME` | | Under `[network]`: picks the port that gets the IP. **Required** with `from-answer`; globs allowed |

## Root password

The answer files don't hold the password hash. They say `root-password-hashed = "@ROOT_PASSWORD_HASH@"`, and the real hash is in `root-password-hash.age`, encrypted with [age](https://age-encryption.org) to the keys in [`recipients.txt`](recipients.txt): the homelab key, the Mac key, and a bootstrap key on each of pve-srv-1, -2 and -3 (`/root/.config/age/bootstrap.key`). pve-srv-1's runs the answer server; -2/-3's let you build pve-srv-1's ISO (`make-isos.sh`) while pve-srv-1 is the one being reinstalled. The answer server (and `make-isos.sh`) decrypt it at install time and fill it in.

**Set or change it:** use the `ansible/playbooks/proxmox/root-password` playbook. From one prompt it sets root on the hosts **and** rewrites `root-password-hash.age`, so the hosts and future installs always match. Steps: [docs/2-proxmox/pve/Root-Password.md](../../docs/2-proxmox/pve/Root-Password.md). (Under the hood it calls `bootstrap/set-root-password.sh --stdin`; running that script alone changes only the install password.)

Because only the encrypted hash is in git, the password doesn't need rotating on a schedule; only if one of the keys in `recipients.txt` leaks (then remove that key and run the playbook).

**Use `root-password-hashed`, not `root-password`.** `root-password` is the *plain* password: a hash put there becomes the literal password. That happened to pve-srv-2 and pve-srv-3 on 2026-10-24 (their root password was the hash string from git) before this was fixed.

**Add a machine that can decrypt** (pve-srv-4, which is installed but has no key in `recipients.txt` yet, or any new host): on it, `apt install age && (umask 077; mkdir -p /root/.config/age; age-keygen -o /root/.config/age/bootstrap.key)`, add the public key it prints to `recipients.txt`, and re-run `set-root-password.sh` (it re-encrypts for the new list; the password itself doesn't change unless you type a new one).
