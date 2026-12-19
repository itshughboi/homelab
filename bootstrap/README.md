---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Bootstrap: install Proxmox on a node

Bare metal → Proxmox on its static IP, with no clicks. After that, Ansible and OpenTofu take over.

| | |
|---|---|
| **Method** | One USB stick (generic installer) + an answer server on pve-srv-1 that hands each node its config by MAC |
| **Nodes** | pve-srv-2/3/4 (mini PCs). pve-srv-1 is excluded on purpose: [reinstalling it](per-node-iso/README.md) is separate |
| **Why this method** | [docs/2-proxmox/provisioning/Overview.md](../docs/2-proxmox/provisioning/Overview.md) |
| **Retired methods** | netboot.xyz (PXE), Ventoy: how they worked and why they failed, in [`_sunset/`](_sunset/README.md) |

```
USB stick ──boot──► installer on the node ──"here are my MACs"──► answer server (pve-srv-1:8000)
                                          ◄──── pve-srv-X.toml ──┘
                    installs on the NVMe, reboots on 10.10.10.X
```

---

## One-time setup

Skip anything already done. The stick only needs rebuilding for a new Proxmox version or a new server address, never for answer-file changes.

### 1. Build the stick

On pve-srv-1 (the tool is amd64-only):

```sh
ssh root@10.10.10.1
proxmox-auto-install-assistant prepare-iso /root/proxmox-ve_9.2-1.iso \
  --fetch-from http \
  --url http://10.10.10.1:8000/answer \
  --output /root/pve-auto-http.iso
```

This makes a copy of the stock ISO that boots straight into the automatic installer, with the server's URL baked in. Write it to a USB stick **directly** (not via Ventoy: the installer can't find its own media there, see [`_sunset/`](_sunset/README.md)). From the Mac:

```sh
scp root@10.10.10.1:/root/pve-auto-http.iso ~/Downloads/
diskutil list                          # find the stick, e.g. /dev/disk4 (external, physical)
diskutil unmountDisk /dev/disk4
sudo dd if=$HOME/Downloads/pve-auto-http.iso of=/dev/rdisk4 bs=4m status=progress
diskutil eject /dev/disk4
```

Check the disk number twice: `dd` overwrites whatever it's pointed at. "Disk not readable" from macOS afterwards is normal: click Ignore.

**Or write the stick on pve-srv-1 itself** (no copying the ISO to the Mac). The built ISO stays in `/root/pve-auto-http.iso`, so check for it first (`ls -lh /root/*.iso`): if it's there, nothing needs rebuilding. pve-srv-1 also has the PBS HDDs and TrueNAS SSDs attached, so identify the stick carefully and write to its **by-id** name, never a bare `/dev/sdX`:

```sh
lsblk -d -o NAME,SIZE,MODEL,TRAN       # run before AND after plugging in: the new TRAN=usb line is the stick
ls -l /dev/disk/by-id/ | grep usb      # its permanent name, e.g. usb-Sony_Storage_Media_5A10090202320-0:0

STICK=/dev/disk/by-id/usb-<name>       # the whole disk, NOT a ...-partN entry
umount "$STICK"-part* 2>/dev/null
dd if=/root/pve-auto-http.iso of="$STICK" bs=4M status=progress conv=fsync
sync
cmp -n $(stat -c%s /root/pve-auto-http.iso) /root/pve-auto-http.iso "$STICK" && echo "stick OK"
```

Not the stick: `sda`/`sdb` (ST8000DM004, PBS), `sdc`/`sdd` (Samsung 870 EVO, TrueNAS), `nvme0n1` (Proxmox). On an old USB 2 stick `dd` takes about 4 minutes (6-7 MB/s); its counter can race ahead and then sit while `conv=fsync` flushes. `cmp` then reads the whole stick back with no output: wait for `stick OK`. `differ` or `EOF` means the write is bad: run `dd` again, and if it fails twice, use another stick.

### 2. Set up the answer server on pve-srv-1

pve-srv-1's repo copy must be on `main` (the paths below exist on `main` from 2026-10-24).

```sh
ssh root@10.10.10.1
git -C ~/homelab checkout main && git -C ~/homelab pull
systemctl link --force /root/homelab/bootstrap/answer-server/proxmox-answers.service
systemctl daemon-reload
# once: the key that decrypts the root password hash (answers/root-password-hash.age).
# pve-srv-1 has had one since 2026-10-25; this does nothing if it exists.
apt install -y age
[ -f /root/.config/age/bootstrap.key ] || (umask 077; mkdir -p /root/.config/age; age-keygen -o /root/.config/age/bootstrap.key)
```

The answer files don't contain the root password hash: they say `@ROOT_PASSWORD_HASH@`, and the server fills it in from `answers/root-password-hash.age` (encrypted). To set or change that password, see [answers/README.md](answers/README.md#root-password).

`--force` replaces an older link of the same name (e.g. from before the folder was renamed).

It can't be enabled, so it never runs on its own: you start it for an install and stop it after. On a later install session, skip the link step: it's already there. Check with `systemctl status proxmox-answers` (`loaded` = linked; `inactive (dead)` = linked but stopped, which is normal between installs). How it works: [answer-server/README.md](answer-server/README.md).

### 3. BIOS on each node

USB boot enabled, Secure Boot **off**. Boot the stick from the **one-time boot menu** (often F7, F11 or F12 at power-on) rather than making USB first in the boot order: a node that keeps booting USB first would reinstall itself whenever the stick is in and the server is up.

---

## Install a node

Do **pve-srv-2 first** and check it before srv-3 and srv-4.

**Start the server before you boot the node.** If you forget, the installer stops with `Connection refused … could not find any answer file`: start it and reboot the node.

```sh
# on pve-srv-1
git -C ~/homelab pull                  # latest answer files
systemctl start proxmox-answers
curl -s http://10.10.10.1:8000/healthz # → ok
journalctl -fu proxmox-answers         # leave this open
```

1. Plug the node into its **permanent trunk port** (VLAN 10). No cable moves later.
2. Boot it from the stick. The journal shows `matched … -> serving pve-srv-X.toml`: **that** is the name and IP it's getting (it goes by MAC, not by the label on the box).
3. **Pull the stick out** as soon as it reboots at the end of the install. Left in, it can boot the installer again and **wipe the node a second time**.
4. About 5-10 minutes after starting, it's up on its static IP: `https://10.10.10.X:8006` (logging in: *After the install*).
5. When the session's installs are done:

```sh
systemctl stop proxmox-answers         # stop serving password hashes and SSH keys
```

### After each new node: pin its port

The mini PCs have two wired ports (`eno1` onboard, `enp…` PCIe). Each answer file says which gets the management IP, pinned by its exact MAC (all three mini PCs are pinned). A new node can start with `filter.ID_NET_NAME = "enp*"` until its first install shows the port. After a node's install, check which port is cabled and how fast it is:

```sh
ip -br link                                  # port names, which one is UP
cat /sys/class/net/<port>/speed              # 2500 = 2.5 GbE, 1000 = 1 GbE
```

Then pin that port's MAC in its answer file (`filter.ID_NET_NAME_MAC = "*<mac without colons>"`) and commit.

---

## After the install

The installer's job ends at "Proxmox on the NVMe with the right IP." The rest is automation:

0. **Log in.** Only the SSH keys in the answer file are allowed (`homelab-mac`, `homelab-athena`), and a reinstalled node has new host keys, so first forget the old one:

   ```sh
   ssh-keygen -R 10.10.10.X
   ssh -i ~/.ssh/homelab-mac_id_ed25519 root@10.10.10.X   # answer "yes" to the new key once
   ```

   The web UI is `https://10.10.10.X:8006` (user `root`, realm *Linux PAM*, the install password from Vaultwarden).
1. **Free repos and updates:** the install has the paid enterprise repos on; switch to the no-subscription repo and upgrade ([BUILD.md, Phase 3](../docs/BUILD.md#phase-3--mini-pcs-and-their-proxmox-cluster)).
2. **Network:** `ansible/playbooks/proxmox/network-setup/` makes the node's bridge VLAN-aware.
3. **Cluster:** the mini PCs form their own cluster, `homelab` (pve-srv-1 stays standalone): `pvecm create homelab` on the first one, `pvecm add 10.10.10.2` on the others ([provisioning README](../docs/2-proxmox/provisioning/README.md#form-the-cluster)).
4. **Root password:** the node already has the install password (from `root-password-hash.age`, saved in Vaultwarden). To change it on every node and for future installs at once: [docs/2-proxmox/pve/Root-Password.md](../docs/2-proxmox/pve/Root-Password.md).
5. **VMs:** the mini PCs host the Talos cluster, built from [opentofu/talos](../opentofu/talos/README.md). VMs on pve-srv-1: [docs/2-proxmox/provisioning → OpenTofu](../docs/2-proxmox/provisioning/README.md#opentofu).

---

## Change or add a node

- **Change a node:** edit `answers/pve-srv-X.toml` ([format notes](answers/README.md)), commit, `git pull` on pve-srv-1. No stick rebuild.
- **Add a node:** new `answers/pve-srv-X.toml` + its MAC in `MAC_TO_NODE` in `answer-server/answer_server.py`. Restart the server if it's running.
- **Reinstall pve-srv-1:** [per-node-iso/README.md](per-node-iso/README.md) (it can't serve its own answers).

## When it goes wrong

**[TROUBLESHOOTING.md](TROUBLESHOOTING.md)**: every error hit so far, with the exact message, the cause and the fix. The most common:

| On the node's screen | Fix |
|---|---|
| `Connection refused` → `could not find any answer file` | The server isn't running: `systemctl start proxmox-answers`, reboot the node |
| `installation failed: no filter defined` | The answer file has no network filter: see TROUBLESHOOTING |
| HTTP 404 / no matching answer | The node's MAC isn't in `MAC_TO_NODE`: the journal shows the MACs it saw |
| `disk in 'disk-selection' not found` | That disk isn't in the machine (or the BIOS hides it): see TROUBLESHOOTING |
| Can't find its install media | The stick went through Ventoy: write it with `dd` |

Last resort: the stock Proxmox ISO and a click-through install (`10.10.10.X/24`, gateway `10.10.10.254`, DNS `10.10.10.8`, hostname `pve-srv-X`). Then carry on with *After the install*.

---

## What's in this folder

| Path | What |
|---|---|
| [`TROUBLESHOOTING.md`](TROUBLESHOOTING.md) | Every error seen so far: message, cause, fix |
| [`answers/`](answers/README.md) | One answer file per node (hostname, IP, disk, password hash, SSH keys) |
| [`answer-server/`](answer-server/README.md) | The server and its systemd unit |
| [`per-node-iso/`](per-node-iso/README.md) | Answer baked into the ISO: only for reinstalling pve-srv-1 |
| [`_sunset/`](_sunset/README.md) | Retired methods (netboot.xyz, Ventoy): how they worked and why they failed |
