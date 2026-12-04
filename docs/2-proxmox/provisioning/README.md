# Provisioning

Everything from bare metal to running VMs: installing Proxmox on a node, forming the cluster,
building the VM template, and creating VMs with Terraform.

A few terms used below:

- **Node:** a physical server running Proxmox VE (pve-srv-1 … pve-srv-4).
- **Cluster:** nodes joined together so they share config and one web UI. **Corosync** is the
  service that keeps them in touch; **quorum** means more than half the nodes can see each other.
- **Template:** a VM that is never started, only copied ("cloned") to make new VMs.
- **cloud-init:** a tool inside the VM image that sets the user, SSH keys and IP on first boot.

Where things stand: **pve-srv-1** runs Athena, dock-prod, TrueNAS, PBS and the Tailscale gateway. **pve-srv-2/3/4** (mini PCs) were installed with Proxmox through the [bootstrap runbook](../../../bootstrap/README.md) (srv-2/3 on 2026-10-24, srv-4 on 2026-11-07); they form their own cluster, `homelab` (pve-srv-1 stays standalone), and host the Talos Kubernetes cluster (one control plane + one worker VM per mini PC, built from [`terraform/talos`](../../../terraform/talos/README.md)).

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
git clone https://github.com/itshughboi/homelab-v2.git
cd homelab-v2
```

---

## Proxmox Cluster {#proxmox-cluster}

### Installation

Steps: [the bootstrap runbook](../../../bootstrap/README.md) (one USB stick + an answer server on
pve-srv-1). Why that method: [Overview.md](Overview.md).

Success looks like: the node answers on `https://10.10.10.X:8006` and `ssh root@10.10.10.X` works
with the `homelab-mac` key.

### Network, then repos and updates

1. **Repos and updates:** switch the new node to the free no-subscription repo and upgrade
   ([BUILD.md, Phase 3](../../BUILD.md#phase-3--mini-pcs-and-their-proxmox-cluster)). Once the
   cluster exists, `ansible/playbooks/proxmox/cluster-update/` does rolling updates.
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

### API token (Terraform)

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

## VM Template (ID 9999) {#vm-template}

Ubuntu VMs clone from Template 9999 on pve-srv-1. ID 9999 puts it at the bottom of the Proxmox UI
list so it never clutters the VM view. (Talos VMs don't use it: they boot a Talos ISO and are built by Terraform, see
[9-talos/02](../../9-talos/02-Build-From-Code.md).)

### VM defaults (any VM, hand-built or templated)

Hypervisor settings for every VM, documented here so VM creation lives in one place:

- **Machine type:** `i440fx` normally; **`q35`** if the VM needs PCI/IOMMU passthrough.
- **Disk:** enable **SSD emulation** (enables TRIM/discard so freed space is reclaimed).
- **CPU type:** `host` (exposes the full CPU feature set to the guest).
- **Memory:** ballooning **off**: avoids over-allocating host RAM across many VMs.
- **NIC:** VirtIO model, and **set MTU explicitly** (1500 for management, 9000 for storage):
  VMs inherit the bridge MTU otherwise; see [pve/Virtual Interfaces.md](../pve/Virtual%20Interfaces.md).
- **QEMU guest agent:** enabled.

There are two ways to produce the template:

### Option A: Ansible playbook (the normal way)

`ansible/playbooks/proxmox/vm-template-refresh/` downloads the latest Ubuntu Noble (24.04) cloud
image, creates VM 9999, configures cloud-init and converts it to a template. It checks the image
checksum and reports to ntfy.

```sh
cd ansible   # ansible.cfg here sets the inventory (inventories/hosts.ini) and SSH key
ansible-playbook playbooks/proxmox/vm-template-refresh/main.yaml
```

It runs on the `proxmox_primary` group (pve-srv-1). Settings at the top of `main.yaml`:
`template_vmid` (9999), `storage_pool` (local-lvm), `ubuntu_release` (noble).

### Option B: manual (a quick one-off)

```sh
# SSH into pve-srv-1
wget https://cloud-images.ubuntu.com/noble/current/noble-server-cloudimg-amd64.img

qm create 9999 --name "ubuntu-2404-cloud" --memory 2048 --net0 virtio,bridge=vmbr1 \
  --cores 2 --ostype l26 --agent enabled=1 --onboot 0

qm importdisk 9999 noble-server-cloudimg-amd64.img local-lvm --format qcow2

disk=$(qm config 9999 | grep '^unused0:' | cut -d: -f2 | tr -d ' ')
qm set 9999 --scsihw virtio-scsi-pci --scsi0 "$disk"
qm resize 9999 scsi0 20G

qm set 9999 --boot order=scsi0 --serial0 socket --vga serial0 \
  --ide2 local-lvm:cloudinit --ipconfig0 ip=dhcp \
  --ciuser hughboi --sshkeys ~/.ssh/authorized_keys

qm template 9999
```

GUI settings and SSH troubleshooting for cloud-init VMs: [pve/cloud-init/](../pve/cloud-init/README.md).

Packer was evaluated for this and never adopted: [_sunset/Packer.md](_sunset/Packer.md).

### Verify

Template 9999 appears in the Proxmox UI on pve-srv-1 with a template icon. It must exist before
Terraform clones from it.

### Rebuild cadence

Re-run the playbook when a new Ubuntu 24.04.x point release is out (it always fetches `current/`)
or before a round of new VMs. Existing VMs are not affected: a clone is a full copy made at
creation time.

---

## Terraform: provision VMs {#terraform}

Terraform describes VMs as code in `terraform/proxmox/`, one `.tf` file per VM, using the
[bpg/proxmox](https://github.com/bpg/terraform-provider-proxmox) provider. The newer workspaces have their own READMEs: `terraform/talos/` (the Talos VMs) and `terraform/pbs/` (PBS from code, run with OpenTofu, `tofu`). The BIND9 workspace is retired (`terraform/_sunset/bind9/`; DNS records are now `network/dns/hughboi.cc.tsv`). Terraform is **not** used for UniFi
([retired](../../1-networking/_sunset/Terraform.md)).

| File | VM | VM ID |
| --- | --- | --- |
| `athena.tf` | athena | 100 in the code (the live VM is 108, see the note below the spec table) |
| `dock-prod.tf` | dock-prod | 110 |

`pbs.tf` is retired (`terraform/_sunset/proxmox-pbs/`, never applied): PBS (VM 106) was built by hand from the PBS installer ISO.

> [!NOTE] dock-prod was installed by hand
> `dock-prod.tf` describes it, but the VM wasn't created by `terraform apply`. The plan is to
> rebuild dock-prod from the template with Terraform (Roadmap, Phase 3). The Talos VMs
> (901–906) are built by the separate workspace `terraform/talos/`, not from this folder.
>
> TODO(owner): which of athena / dock-prod are actually in Terraform state today (created by
> `apply` or imported)?

### Setup

```sh
cd terraform/proxmox/
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars
```

Minimum required in `terraform.tfvars`:
```hcl
proxmox_api_url   = "https://10.10.10.1:8006/api2/json"
proxmox_api_token = "terraform@pve!terraform=<your-token>"
ssh_public_key    = "ssh-ed25519 AAAA... homelab-mac"
```

`terraform.tfvars` is in `.gitignore`: never commit it.

### Apply

```sh
terraform init
terraform plan   # review: it must not want to replace a running VM
terraform apply  # then wait 60-90 s for cloud-init to finish
```

Success looks like: `plan` shows only the change you meant, and after `apply` the new VM answers
on SSH with the `homelab-mac` key.

### VM spec table {#vm-spec-table}

> This table is the source of truth for **resource sizing** (vCPU/RAM/disk). The source of truth
> for **addressing** (IPs, MACs, VLAN, placement) is the network inventory:
> [MAC Reservations.md](../../1-networking/Unifi/Assignments/MAC%20Reservations.md). If the IP
> columns ever disagree, the inventory wins.

| VM | VM ID | VLAN | IP | vCPU | RAM | Disk | Node | Made by |
| --- | --- | --- | --- | --- | --- | --- | --- | --- |
| athena | 108 | 10 | 10.10.10.8 | 4 | 8 GB | 50 GB | pve-srv-1 | `athena.tf` (describes it) |
| pbs | 106 | 10/40 | 10.10.10.6 | 2 | 8 GB | 25 GB | pve-srv-1 | by hand, from the PBS installer ISO |
| dock-prod | 110 | 10/40 | 10.10.10.10 | 4 | 16 GB | 200 GB | pve-srv-1 | by hand (`dock-prod.tf` describes it) |
| Talos cp1, cp2, cp3 | 901, 902, 903 | 30 | 10.10.30.51, .52, .53 | 2 | 6 GB | 32 GB | pve-srv-2, -3, -4 | `terraform/talos` |
| Talos w1, w2, w3 | 904, 905, 906 | 30 | 10.10.30.61, .62, .63 | 4 | 20 GB | 32 GB + 100 GB | pve-srv-2, -3, -4 | `terraform/talos` |

> [!NOTE] Athena's VM ID is 108
> The running VM is **108** (start order in `ansible/inventories/host_vars/pve-srv-1.yaml`, the PBS job, the backup-freshness check). `terraform/proxmox/athena.tf` still says `vm_id = 100`: that file describes how Athena would be built, it does not manage the running VM. Change it to 108 before anyone runs `terraform plan` against it.

Talos sizes come from `terraform/talos/variables.tf` (`sizes`; a worker can get more memory through `worker_memory_override`); IPs, MACs, VM IDs and hosts from `talos/lab/nodes.txt`.

> **Dual-homed:** `10/40` = a management NIC plus a VLAN-40 storage NIC (MTU 9000).
> PBS's 25 GB is the OS disk only: its backup data lives on 2× passed-through 8 TB HDDs.
> **TrueNAS is a manual appliance** (not Terraform), so it's deliberately not in this table: see
> [4-storage](../../4-storage/index.md). Nor is the Tailscale gateway VM.

### State backend

Default is local state. To use the Gitea HTTP backend (recommended):
```sh
export TF_HTTP_PASSWORD=<gitea-api-token>
terraform init -migrate-state
```

See `terraform/proxmox/backend.tf` for config.

### Day-2 VM operations

**Add a new VM:**
1. Create a new `.tf` file (copy `athena.tf` as a starting point)
2. `terraform plan` to preview
3. `terraform apply`: Proxmox clones template 9999 and boots it

**Resize a disk:** [pve/vm-disk-expansion/](../pve/vm-disk-expansion/README.md) (in Terraform: change
`size` in the `.tf` file and `apply`, then grow the partition inside the VM as that page shows).

**Destroy a single VM:**
```sh
terraform destroy -target=proxmox_virtual_environment_vm.<name>
```

> [!WARNING]
> **Don't edit Terraform-managed VMs in the Proxmox GUI.** GUI changes cause state drift and
> `terraform apply` will revert them. For a VM made by hand, `terraform import` it first, then
> manage it in code.

---

## Troubleshooting

| Problem | Fix |
| --- | --- |
| Node SSH unreachable | Serial console: `screen /dev/cu.usbserial-XXXX 115200`; or the node's own screen and keyboard |
| Cluster lost quorum | `pvecm status` on each node: how many can see each other? With 3 nodes, 2 are needed ([Corosync](../pve/Corosync.md)) |
| Corosync fencing loop | Stop the problem node; check whether its one port is saturated (backups, copies) or QoS is misconfigured |
