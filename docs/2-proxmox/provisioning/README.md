# Provisioning

Everything from bare metal to running VMs: installing Proxmox on a node, forming the cluster,
building the VM template, and creating VMs with OpenTofu.

A few terms used below:

- **Node:** a physical server running Proxmox VE (pve-srv-1 … pve-srv-4).
- **Cluster:** nodes joined together so they share config and one web UI. **Corosync** is the
  service that keeps them in touch; **quorum** means more than half the nodes can see each other.
- **Template:** a VM that is never started, only copied ("cloned") to make new VMs.
- **cloud-init:** a tool inside the VM image that sets the user, SSH keys and IP on first boot.

Where things stand: **pve-srv-1** runs Athena, dock-prod, TrueNAS, PBS and the Tailscale gateway. **pve-srv-2/3/4** (mini PCs) were installed with Proxmox through the [bootstrap runbook](../../../bootstrap/README.md) (srv-2/3 on 2026-10-24, srv-4 on 2026-11-07); they form their own cluster, `homelab` (pve-srv-1 stays standalone), and host the Talos Kubernetes cluster (one control plane + one worker VM per mini PC, built from [`opentofu/talos`](../../../opentofu/talos/README.md)).

---

## Prerequisites

### SSH keys

Two separate keys are used:

**Mac key** (`homelab-mac`): the bootstrap key, needed before Athena exists. It goes into the
Proxmox answer files and into every VM through cloud-init, so you can SSH in from your laptop.

```sh
ssh-keygen -t ed25519 -C "homelab-mac" -f ~/.ssh/homelab-mac_id_ed25519
```

Keep a copy in Vaultwarden. Once Semaphore drives Ansible from Athena, this key is mostly for
troubleshooting from the Mac.

A second key, `homelab-athena_id_ed25519` (Athena → managed hosts), is set up later: see
[3-athena/](../../3-athena/index.md).

### Clone the repo

*Gitea*
```sh
git clone https://gitea.hughboi.cc/hughboi/homelab.git
cd homelab
```

*GitHub*
```sh
git clone https://github.com/itshughboi/homelab-mirror.git homelab   # private: needs your GitHub login
cd homelab
```

---

## Proxmox Cluster {#proxmox-cluster}

### Installation

Steps: [the bootstrap runbook](../../../bootstrap/README.md) (one USB stick + an answer server on
pve-srv-1). Why that method: [Overview.md](Overview.md).

Success looks like: the node answers on `https://10.10.10.X:8006` and `ssh root@10.10.10.X` works
with the `homelab-mac` key.

### Network, then repos and updates

1. **Repos and updates:** switch the new node to the free no-subscription repo and upgrade ([BUILD.md, Phase 3](../../BUILD.md#phase-3--mini-pcs-and-their-proxmox-cluster)). Once the cluster exists, `talos/lab/scripts/host-update.sh` does rolling updates.
2. **Network:** `ansible/playbooks/proxmox/network-setup/` writes the node's VLAN-aware bridge
   (it never touches pve-srv-1, whose network is managed by hand). Per-node values (`pve_mgmt_nic`,
   `pve_mgmt_bridge`) are in `ansible/inventories/host_vars/pve-srv-N.yaml`. Layout:
   [pve/Virtual Interfaces.md](../pve/Virtual%20Interfaces.md).

Both use the shared inventory `ansible/inventories/hosts.ini` (group `pve`).

### Form the cluster

The cluster is the **mini PCs only**, named `homelab`. pve-srv-1 stays standalone so it never
depends on quorum. Corosync runs on the management IP over each node's one cabled port for now
([pve/Corosync.md](../pve/Corosync.md)).

```sh
# On pve-srv-2, once:
pvecm create homelab

# On pve-srv-3, then pve-srv-4 (no VMs on them yet, same Proxmox version):
pvecm add 10.10.10.2            # asks for pve-srv-2's root password (or add --use_ssh)

# Check:
pvecm status  # look for: Quorate: Yes, and every mini PC listed
```

Success looks like: `pvecm status` shows the mini PCs and `Quorate: Yes`, and each mini PC's web UI
shows all of them under *Datacenter*.

Link (ring) design, why there is **no QDevice**, and what a split does: [pve/Corosync.md](../pve/Corosync.md).
(The QDevice setup steps are kept in [_sunset/QDevice.md](_sunset/QDevice.md).)

### Configure storage

In the Proxmox UI or CLI:
- `local-lvm` (thin-provisioned LVM) on each node for VM disks
- PBS as the backup target: the `proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`) adds the storage `pbs` with a backup-only token ([4-storage/PBS](../../4-storage/PBS/README.md))

### API token (OpenTofu)

```sh
pveum user add terraform@pve
pveum aclmod / -user terraform@pve -role Administrator
pveum user token add terraform@pve terraform --privsep=0
# Copy immediately: it's shown once only. Store it in Vaultwarden.
```

### Host best practices

Host setup and operational best practices live in one place:
[pve/README.md → Host Best Practices](../pve/README.md#host-best-practices).

---

## VM Template (ID 9026) {#vm-template}

Ubuntu VMs on pve-srv-1 are cloned from template **9026** (`ubuntu-2604-cloud`, Ubuntu 26.04 cloud image). OpenTofu builds it: [`opentofu/vms/template.tf`](../../../opentofu/vms/template.tf). (Talos VMs don't use it: they boot a Talos ISO and are built by `opentofu/talos`, see [9-talos/02](../../9-talos/02-Build-From-Code.md).)

- **The image** is one dated build of Ubuntu 26.04's release image: `ubuntu_image_base` in `opentofu/vms/variables.tf` names its `release-YYYYMMDD` folder. Its checksum is read from that build's `SHA256SUMS` at plan time and is part of the file name. VMs already cloned are full copies and are not touched.
- **To refresh the template:** set `ubuntu_image_base` to a newer folder from https://cloud-images.ubuntu.com/releases/26.04/, then `scripts/tofu.sh vms apply`: the plan shows the image and the template being replaced. It was pinned on 2026-12-14 so a new Ubuntu build no longer shows as drift.
- **Upload path:** the image goes from the Mac to pve-srv-1 through the Proxmox API, as content type `import` on the storage `local`, so the OpenTofu token needs no host-wide rights. `scripts/pve-tofu-token.sh --apply vms` gives the token that right and turns the content type on.

Until 2026-12-07 the template came from the `proxmox/vm-template-refresh` playbook (retired: `ansible/playbooks/_sunset/vm-template-refresh/`). The old 24.04 templates are gone (9999 earlier, 3333 deleted the same day).

### VM defaults (any VM, hand-built or templated)

Hypervisor settings for every VM, documented here so VM creation lives in one place:

- **Machine type:** `i440fx` normally; **`q35`** if the VM needs PCI/IOMMU passthrough.
- **Disk:** discard on (freed space goes back to the thin pool); SSD emulation where the guest should TRIM.
- **CPU type:** `host` (exposes the full CPU feature set to the guest).
- **Memory:** ballooning **off**: a ballooned VM gets squeezed when the host is full (dock-prod lived in swap that way until 2026-12-07).
- **NIC:** VirtIO model, and **set MTU explicitly** (1500 for management, 9000 for storage): VMs inherit the bridge MTU otherwise; see [pve/Virtual Interfaces.md](../pve/Virtual%20Interfaces.md).
- **QEMU guest agent:** enabled (installed by the playbooks; off at first boot of a cloud image).

GUI settings and SSH troubleshooting for cloud-init VMs: [pve/cloud-init/](../pve/cloud-init/README.md). Packer was evaluated and never adopted: [_sunset/Packer.md](_sunset/Packer.md).

---

## OpenTofu: VMs as code {#opentofu}

Every VM is described by an OpenTofu (`tofu`) folder with the [bpg/proxmox](https://github.com/bpg/terraform-provider-proxmox) provider, its own token and its state encrypted in git:

| Folder | VMs | How |
| --- | --- | --- |
| [`opentofu/vms`](../../../opentofu/vms/README.md) | runner (111), monitor (112), the template (9026) | Built by OpenTofu: cloned from the template, set up by cloud-init and the playbooks |
| [`opentofu/vms`](../../../opentofu/vms/README.md) (`imported.tf`) | Athena (108), dock-prod (110), tailscale-gateway (1000) | Built by hand long ago, taken over on 2026-12-07 with import blocks: OpenTofu manages their size, disks and network, and refuses to destroy them (a rebuild is a PBS restore) |
| [`opentofu/talos`](../../../opentofu/talos/README.md) | Talos cp1–3, w1–3 (901–906) on the mini PCs | Built by OpenTofu |
| [`opentofu/pbs`](../../../opentofu/pbs/README.md) | PBS VMs from the installer ISO (unattended) | Written and tested on a test VM; the real PBS gets built with it on pve-nas |

Not in code yet: **TrueNAS (105) and PBS (106)** on pve-srv-1. Both move to pve-nas soon and are built there from code (`opentofu/pbs`, and a TrueNAS folder on the same pattern); the passed-through disks or HBA are attached once with `qm set` (the API token is not allowed to pass hardware through) and ignored by OpenTofu after that.

What stays outside OpenTofu on purpose: the **start order** (needs `Sys.Modify` on `/`; the `proxmox/vm-startup-order` playbook sets it from `ansible/inventories/host_vars/pve-srv-1.yaml`) and **PCI or raw-disk passthrough** (root only).

Change a VM: edit its folder, `tofu plan` (read it: it must not replace a running VM), `tofu apply`, then save the encrypted state as the folder's README says. Don't change these VMs in the Proxmox UI: the next plan undoes it.

### VM spec table {#vm-spec-table}

> This table is the source of truth for **resource sizing** (vCPU/RAM/disk). The source of truth for **addressing** (IPs, MACs, VLAN, placement) is the network inventory: [MAC Reservations.md](../../1-networking/Unifi/Assignments/MAC%20Reservations.md). If the IP columns ever disagree, the inventory wins.

| VM | VM ID | VLAN | IP | vCPU | RAM | Disk | Node | Made by |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| tailscale-gateway | 1000 | 80 | 10.10.80.10 | 2 | 2 GB | 15 GB | pve-srv-1 | by hand; `opentofu/vms` (imported) |
| TrueNAS | 105 | 10/40 | 10.10.10.5 | 4 | 32 GB | 25 GB + 2× 4 TB SSD passed through | pve-srv-1 | by hand (moves to pve-nas) |
| pbs | 106 | 10/40 | 10.10.10.6 | 2 | 6 GB | 25 GB + 2× 8 TB HDD passed through | pve-srv-1 | by hand (moves to pve-nas) |
| athena | 108 | 10 | 10.10.10.8 | 2 | 6 GB | 50 GB | pve-srv-1 | by hand; `opentofu/vms` (imported) |
| dock-prod | 110 | 10 | 10.10.10.10 | 8 | 12 GB | 600 GB | pve-srv-1 | by hand; `opentofu/vms` (imported) |
| runner | 111 | 10 | 10.10.10.11 | 4 | 4 GB | 60 GB | pve-srv-1 | `opentofu/vms` |
| monitor | 112 | 10 | 10.10.10.12 | 4 | 6 GB | 20 GB + 60 GB | pve-srv-1 | `opentofu/vms` |
| Talos cp1, cp2, cp3 | 901, 902, 903 | 30 | 10.10.30.51, .52, .53 | 2 | 6 GB | 32 GB | pve-srv-2, -3, -4 | `opentofu/talos` |
| Talos w1, w2, w3 | 904, 905, 906 | 30 | 10.10.30.61, .62, .63 | 4 | 20 GB | 32 GB + 100 GB | pve-srv-2, -3, -4 | `opentofu/talos` |

Talos sizes come from `opentofu/talos/variables.tf` (`sizes`; a worker can get more memory through `worker_memory_override`); IPs, MACs, VM IDs and hosts from `talos/lab/nodes.txt`. `10/40` = a management NIC plus a VLAN-40 storage NIC (MTU 9000). dock-prod's second NIC is on VLAN 10 live, not 40: see [4-storage/TrueNAS](../../4-storage/TrueNAS/README.md).

**Resize a disk:** [pve/vm-disk-expansion/](../pve/vm-disk-expansion/README.md).

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Node SSH unreachable | Serial console: `screen /dev/cu.usbserial-XXXX 115200`; or the node's own screen and keyboard |
| Cluster lost quorum | `pvecm status` on each node: how many can see each other? With 3 nodes, 2 are needed ([Corosync](../pve/Corosync.md)) |
| Corosync fencing loop | Stop the problem node; check whether its one port is saturated (backups, copies) or QoS is misconfigured |
