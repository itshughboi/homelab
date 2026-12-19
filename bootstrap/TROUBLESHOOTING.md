---
tags: [area/proxmox, type/runbook]
reviewed: 2026-12-18
---

# Bootstrap troubleshooting

Every problem actually hit while getting node installs to work, with the message you'll see, why it happens and the fix. Search this page for the error text. Steps are in [the runbook](README.md).

**Where to look first:**

| Where | How |
|---|---|
| The node's screen | The installer prints its error and stops (it doesn't reboot-loop) |
| The answer server's log | On pve-srv-1: `journalctl -fu proxmox-answers` (every request, MACs seen, file served or refused) |
| Is the server up? | `systemctl status proxmox-answers`, `curl http://10.10.10.1:8000/healthz` → `ok` |
| Is an answer file valid? | `proxmox-auto-install-assistant validate-answer bootstrap/answers/pve-srv-X.toml` (on any Proxmox host) |
| What URL is on the stick? | Mount the ISO: `cat /mnt/auto-installer-mode.toml` ([answer-server README](answer-server/README.md#which-url-is-on-a-stick)) |

---

## On the node, during the install

### `fetching answer file via http failed: … Connection refused` → `Error: aborting: could not find any answer file!`

The installer got an IP from DHCP and reached pve-srv-1, but **nothing was listening on port 8000**.

- **The server isn't running.** The usual cause: it's on-demand and you forgot to start it (hit on 2026-10-24). On pve-srv-1: `systemctl start proxmox-answers`, check `curl http://10.10.10.1:8000/healthz`.
- **The unit isn't installed** (`Unit proxmox-answers.service not found`): do the runbook's one-time setup (`systemctl link …`). It's lost when pve-srv-1 is reinstalled.
- **The Proxmox firewall is on** (usually a timeout rather than refused): allow TCP 8000 from `10.10.10.0/24` to pve-srv-1.

Then **reboot the node** from the stick: the installer doesn't retry once it has aborted.

### `could not find any answer file`, and **nothing** in the server log

The node never reached the server. If its screen shows an address like `10.10.99.x` (or a boot request to `10.10.99.99`), it's on the retired **provisioning VLAN 99**: the firewall blocks VLAN 99 → management, so the request never arrives. Hit on 2026-10-24: pve-srv-2 on the USW Flex Mini's port 2 got `10.10.99.161` although that port is documented as Management. Moving the cable to a Management port fixed it.

- In UniFi, open the client (by MAC) and check **Uplink** (which switch and port) and its **Virtual Network Override**; then that port's **Native VLAN** (must be Management).
- A Flex Mini can hold an old port config until re-provisioned (Device → Manage → Provision).
- 10.10.99.99 was the old netboot server, which VLAN 99's DHCP advertised until 2026-11-27. Harmless on its own.

### Times out fetching the answer / `No route to host`

The installer can't reach `10.10.10.1` at all.

- The node isn't on the management VLAN: plug it into its **trunk port** (VLAN 10 untagged).
- No DHCP lease: the installer needs a temporary IP on VLAN 10 to fetch its answer. Check the UniFi client list for the node's MAC.
- The stick points somewhere else: read its URL (above). A stick built for dock-prod says `10.10.10.10`. Rebuild it for `10.10.10.1` (runbook, step 1).

### HTTP 404 / `no matching answer for this host`

The server is up but **doesn't know this machine's MAC**. The journal says `no answer matched <ip>; MACs seen: [...]`.

- New or replaced hardware (new NIC, new mini PC): add one of the listed MACs to `MAC_TO_NODE` in `answer-server/answer_server.py`, commit, `git pull` on pve-srv-1, `systemctl restart proxmox-answers`.
- **pve-srv-1 is refused on purpose** (its MAC is commented out). To reinstall it, see [per-node-iso](per-node-iso/README.md).

### The installer can't find its install media (`no device with valid ISO found`, no CD-ROM)

The ISO was handed to the installer some way other than as a real disk.

- **Booted through Ventoy** (hit in 2026): Ventoy maps the ISO through its own emulation and the Proxmox installer can't find itself. Write the ISO **directly** to the stick with `dd` (runbook, step 1). [Post-mortem](../docs/2-proxmox/provisioning/_sunset/Ventoy.md).
- **Network boot** (netboot.xyz, loading the ISO as an initrd): same failure, retired. [Post-mortem](../docs/2-proxmox/provisioning/_sunset/Netboot/README.md).

### The installer rejects the answer file (parse error, unknown field, missing field)

The file doesn't match this Proxmox version's format. Field names changed between versions, and blog posts show old ones (e.g. `ssh_public_keys` is a hard error; `fqdn` must be under `[global]`; `mailto` is required in practice). The table of right/wrong names is in [answers/README.md](answers/README.md#format-notes).

Always run `validate-answer` before booting anything. An existing, running node is no proof its file works: `pve-srv-1.toml` failed validation in 2026 although pve-srv-1 was up (it had been installed another way).

### `installation failed: no filter defined`

The answer file has a static IP (`source = "from-answer"`) but **no network filter** saying which port gets it. The installer requires one; `validate-answer` does **not** catch this (hit on 2026-10-24 with the filter commented out). Every answer file now sets one under `[network]`:

- Exact: `filter.ID_NET_NAME_MAC = "*c8ffbf03f351"` (the cabled port's MAC, no colons).
- By name: `filter.ID_NET_NAME = "enp*"` (the PCIe port on these mini PCs).

To find the cabled port's MAC during an install: the server log lists every port (`network_interfaces`), and on pve-srv-1 `ip neigh show <installer's DHCP IP>` shows which MAC the installer used. Fix the file, `git pull` on pve-srv-1, reboot the node from the stick.

### The node installs under the wrong name / IP

Name and IP come from **which answer file matches its MAC**, not from what's written on the box. The journal says `matched … via <mac> -> serving pve-srv-X.toml`. On 2026-10-24 the box plugged in as "pve-srv-2" turned out to be pve-srv-4: trust the journal. Label the boxes by what the server matches, or swap the MACs in `MAC_TO_NODE`.

### `installation failed: disk in 'disk-selection' not found`

The disk named in `disk-list` (e.g. `nvme0n1`) doesn't exist on this machine. `validate-answer` can't catch it: it only checks the file's format, not the hardware. Hit on 2026-10-24: pve-srv-4 showed **no NVMe at all**, only its 512 GB SATA SSD (`sda`, model `RS512GSSD310`).

See what disks the machine has: boot the stick, **Advanced Options → Install Proxmox VE (Graphical, Debug Mode)**. The first shell is bare (no `lsblk`): `cat /proc/partitions` works there. Type `exit` once for a second shell inside the full installer, where `lsblk -d -o NAME,SIZE,TRAN,MODEL` and `proxmox-auto-install-assistant device-info -t disk` work. Power off there (a second `exit` starts the manual installer).

- Different name (e.g. `nvme1n1`): fix `disk-list`.
- NVMe missing entirely: enable the M.2/NVMe slot in the BIOS (SATA mode AHCI, not RAID), or check the drive is installed and seated.
- The machine really has one disk: point `disk-list` at it, knowing Longhorn then shares it.
- The boot drive is a **SATA** M.2, not NVMe: it shows up as `sdX`. That was pve-srv-4's case (resolved 2026-11-07): `disk-list = ["sda"]`, with `sdb` the Longhorn disk. `sdX` names follow detection order, so check `lsblk` again if a disk is ever added or moved.

### `unable to initialize physical volume /dev/sda3` (or another partition)

The installer partitioned the disk, then `pvcreate` failed on the LVM partition. Hit on pve-srv-4 on 2026-11-07, right after its `disk-list` was fixed: the previous failed attempts had left a half-written partition table. In the debug shell `pvs`/`vgs` showed no old LVM, `lsblk -f` showed three empty partitions, and `wipefs -n /dev/sda` only found the GPT and protective MBR.

Fix: boot **Debug Mode**, then erase the **install** disk only (it is reinstalled anyway) and boot the stick normally:

```sh
lsblk -f; pvs; vgs                       # look first: which disk, any old 'pve' volume group?
wipefs -n /dev/sda                       # list signatures without erasing
wipefs -a /dev/sda                       # erase them (install disk only, never the Longhorn disk)
```

- An old `pve` volume group (e.g. from an earlier install): `vgchange -an pve` before `wipefs`. If it's on the **other** disk, look before erasing anything there.
- Fails again on a clean disk: `dmesg | grep -iE 'sda|ata[0-9]|i/o error|reset'`. I/O errors or link resets mean BIOS SATA mode (must be AHCI), a badly seated M.2 or a failing drive.

### Disk error, or Proxmox installed on the wrong disk

`[disk-setup]` matched more than the boot disk. `filter.ID_TYPE = "disk"` matches **every** disk: the mini PCs' SATA (Longhorn) disk and pve-srv-1's backup HDDs/SSDs too. Every answer file pins its boot disk in `disk-list` (`nvme0n1`, or `sda` on pve-srv-4); check `lsblk` on the node if the name differs.

### Machine boots its old OS, or the stick isn't offered

BIOS: USB boot enabled, Secure Boot **off**. Pick the stick from the one-time boot menu (often F7, F11 or F12) rather than putting USB first in the boot order (runbook, step 3: a node that always boots USB first can reinstall itself); some mini PCs only list the stick there anyway.

---

## After the install

### Node installed but unreachable on `10.10.10.X`

The management IP went to a port that isn't cabled to the trunk: the network filter in its answer file matched the wrong one. On the node's console, `ip -br link` shows which port has the IP and which has link. Pin the cabled port's MAC (`filter.ID_NET_NAME_MAC`, see *no filter defined* above) and reinstall, or move the cable for now.

### Does the node's switch port carry VLAN 30 (Talos)? A test that fails for the wrong reason

On a VLAN-aware `vmbr0`, `bridge-vids 2-4094` allows the VLANs on the physical port, not on the bridge's own interface, so a host-side `vmbr0.30` can't send even when VMs with `tag=30` work fine. Allow VLAN 30 on the bridge itself for the test, then remove everything (2026-11-07, pve-srv-4):

```sh
bridge vlan show dev enp3s0 | head -3          # 1 PVID untagged, then 2-4094
bridge vlan add dev vmbr0 vid 30 self
ip link add link vmbr0 name vmbr0.30 type vlan id 30
ip addr add 10.10.30.250/24 dev vmbr0.30 && ip link set vmbr0.30 up
ping -c3 10.10.30.254; ping -c3 10.10.30.51    # VLAN 30 gateway, cp1
ip link del vmbr0.30; bridge vlan del dev vmbr0 vid 30 self
```

No answer even then: compare with the same test on pve-srv-2; if only the new node fails, check its switch port profile in UniFi (VLAN 30 allowed tagged).

### The node got old settings (e.g. old DNS, old disk setting)

pve-srv-1 served an **old copy** of the answer files: the server reads the repo on pve-srv-1's disk, not Gitea. `git -C ~/homelab pull` on pve-srv-1 before an install session. (Hit in 2026: its copy was months behind.)

### `WARNING: REMOTE HOST IDENTIFICATION HAS CHANGED!`

Expected after a reinstall: the fresh install made new host keys and your Mac remembers the old ones. `ssh-keygen -R 10.10.10.X` (and `ssh-keygen -R pve-srv-X.hughboi.cc` if you use the name), then connect and accept the new key once. To be sure it's the new install and not someone in the middle, compare the fingerprint SSH shows with the one on the node's console (`ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub`).

### `known_hosts:NN: invalid line` / `Not replacing existing known_hosts file because of errors`

`ssh-keygen -R` refuses to edit a `known_hosts` with a broken line, so the old key stays. Look at the line it names (`sed -n 'NNp' ~/.ssh/known_hosts`): a line that's only a key with no host in front is junk from a bad paste. Back the file up, delete that line (`sed -i '' 'NNd' ~/.ssh/known_hosts` on macOS), then run `ssh-keygen -R` again. (Hit on 2026-10-24: line 57.)

### `Permission denied (publickey,password)`

The node only accepts the keys in its answer file (`root-ssh-keys`): `homelab-mac` and `homelab-athena`. SSH doesn't offer `~/.ssh/homelab-mac_id_ed25519` by default, so name it: `ssh -i ~/.ssh/homelab-mac_id_ed25519 root@10.10.10.X`. Or add a `Host 10.10.10.*` block with that `IdentityFile` to `~/.ssh/config`.

### `pvecm add` fails or the cluster has no quorum

`An error occurred on the cluster node: cluster not ready - no quorum?` → `Cluster join aborted!` (pve-srv-4, 2026-11-07): the existing cluster wasn't quorate at that moment. Nothing changed on the joining node. Check `pvecm status` on pve-srv-2 (`Quorate: Yes`, every member listed), then run the same `pvecm add 10.10.10.2` again: the second try went through ("successfully added node"). With only two members, both must be up for quorum; with three, any one can be down.

- Join a **mini PC** (`pvecm add 10.10.10.2`), never pve-srv-1: it stays standalone.
- The joining node must have no VMs and the same Proxmox version (update it first).
- `pvecm add` asks for the first node's root password; with `--use_ssh` it uses SSH keys instead.
- With only two nodes joined, both must be up for quorum: on the survivor, `pvecm expected 1` ([Corosync](../docs/2-proxmox/pve/Corosync.md)).

---

## Building and writing the stick

### `dd: … No such file or directory` for `if=~/…`

`~` isn't expanded after `if=`. Use `if=$HOME/Downloads/pve-auto-http.iso`.

### `dd: /dev/rdiskN: Resource busy`

The stick is still mounted: `diskutil unmountDisk /dev/diskN` first.

### macOS: "The disk you inserted was not readable by this computer"

Normal for a Linux installer stick. Click **Ignore**. Don't initialise it.

### Is the stick good?

On pve-srv-1, with the stick plugged in (`lsblk` to find it, e.g. `sde`): `cmp -n $(stat -c%s /root/pve-auto-http.iso) /root/pve-auto-http.iso /dev/sde` (silence = it matches). Nothing needs unmounting after `dd`: it writes to the raw device and nothing gets mounted.

### `proxmox-auto-install-assistant: command not found` (or it won't run on the Mac)

The tool is amd64 Linux only and ships with Proxmox. Run it on pve-srv-1 (or any Proxmox host).

---

## On pve-srv-1, running the server

### `git pull` fails (`Could not resolve host: gitea.hughboi.cc`)

DNS (BIND on Athena) or Gitea is down. **You don't need either:** the copy already on disk works, or copy the answer files over from the Mac: `scp bootstrap/answers/*.toml root@10.10.10.1:/root/homelab/bootstrap/answers/`.

### Old ISOs are still in `per-node-iso/out/` after `git pull`

They aren't tracked by git, so `git pull` never touches them. They hold old answer files (and password hashes): `rm -rf ~/homelab/bootstrap/per-node-iso/out`.

### The service starts but immediately exits (`can't open file …`)

The unit's sandbox (`PrivateTmp`, read-only system) hides `/tmp` and blocks writes. Keep the repo in `/root/homelab` (the paths in `proxmox-answers.service`); don't run it from `/tmp`.

### `systemctl link …: File exists` (or the unit runs the old file)

A unit named `proxmox-answers.service` is already linked from somewhere else (e.g. the folder's old name, bootstrap/proxmox-answer-server). Use `systemctl link --force <new path>`, then `systemctl daemon-reload`.

### The node installed again (or wiped) after it was already done

The stick was still in and the node booted from USB again while the server was running. Pull the stick as soon as an install finishes, boot it from the one-time boot menu instead of a permanent USB-first order, and stop the server when the session is over.

### `systemctl enable proxmox-answers` fails

On purpose: the unit has no `[Install]` section, so it can never start on boot (it serves password hashes). Start it for a session and stop it after.

---

## Retired methods' problems

PXE/netboot.xyz (UEFI HTTP-boot hang, TFTP vs HTTP roots, file ownership `Permission denied`, stock assets without the auto-installer) and Ventoy have their own write-ups: [`_sunset/`](_sunset/README.md).
