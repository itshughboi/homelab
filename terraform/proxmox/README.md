## Proxmox Terraform

Describes the Proxmox VMs Athena and dock-prod with the [bpg/proxmox](https://github.com/bpg/terraform-provider-proxmox) provider, each cloned from template 9999. (The k3s VMs that used to be here were never built: [`../_sunset/k3s/`](../_sunset/README.md).)

> [!WARNING] Has drift: `terraform plan` before anything else
> There's no shared state (see *State Backend*), and the code doesn't fully match the live VMs:
> live Athena is VM **108** but `athena.tf` says `vm_id = 100`, and dock-prod was installed by hand.
> A `plan` from a machine without the state file wants to create VMs that already exist. Treat
> these files as a description of the VMs; apply only a change you've seen in `plan`, ideally with
> `-target`.

---

## Setup

### 1. Proxmox API Token (preferred over user password)

```bash
# In Proxmox UI:
# Datacenter → Permissions → Users → Add
#   Username: terraform@pve, Realm: pve
# Datacenter → Permissions → API Tokens → Add
#   User: terraform@pve, Token ID: terraform, Privilege Separation: unchecked
# Datacenter → Permissions → Add (User/API Token Permission)
#   Path: /, Token: terraform@pve!terraform, Role: Administrator

# Or via CLI on a Proxmox node:
pveum user add terraform@pve
pveum aclmod / -user terraform@pve -role Administrator
pveum user token add terraform@pve terraform --privsep=0
```

Store the token secret in Vaultwarden — it's shown only once.

### 2. Create your tfvars file

```bash
cp terraform.tfvars.example terraform.tfvars
# Fill in: proxmox_api_url, proxmox_api_token, ssh_public_key, proxmox_master
```

> `terraform.tfvars` is in `.gitignore` — never commit it.

### 3. VM template

The VM template (ID 9999) must exist on the node before Terraform can clone it. Build it with the
Ansible playbook `ansible/playbooks/proxmox/vm-template-refresh/` (see its README), or by hand
([docs/2-proxmox/provisioning](../../docs/2-proxmox/provisioning/README.md)).

### 4. Init and apply

```bash
terraform init
terraform plan    # always review before apply
terraform apply
```

---

## State Backend

See `backend.tf` for options. Default is local state (fine for solo use).

**Recommended**: Gitea HTTP backend — uses Gitea's built-in package registry, no S3 needed:
```bash
export TF_HTTP_PASSWORD=<gitea-api-token>
terraform init -migrate-state
```

> Never commit `terraform.tfstate` or `terraform.tfstate.backup` — both are in `.gitignore`.

---

## Day-2 Operations

### Add a new VM
1. Create a new `.tf` file (copy `athena.tf` as a template)
2. `terraform plan` to preview
3. `terraform apply` — Proxmox clones the template and boots the VM

### Resize a disk
```bash
# Terraform manages disk size — change the `size` in the .tf file, then:
terraform apply
# Proxmox resizes the disk; you still need to grow the partition inside the VM:
#   sudo growpart /dev/sda 1
#   sudo resize2fs /dev/sda1
```

### Destroy a single VM
```bash
terraform destroy -target=proxmox_virtual_environment_vm.dock-prod
```

### Destroy everything
```bash
terraform destroy
# WARNING: this destroys all VMs defined in this directory
```

---

## VM Management Rules

- **Never edit Terraform-managed VMs in the Proxmox GUI.** Proxmox and Terraform share state only through the `.tfstate` file — GUI changes cause drift and `terraform apply` will revert them.
- If you need a one-off change, use `terraform import` first, then manage it via code.
- Snapshots are fine to take manually in the GUI — Terraform doesn't manage them.

---

## VMs in this folder

| File | VM | VM ID (code) | Management IP | Notes |
|------|----|--------------|---------------|-------|
| `athena.tf` | Athena | 100 | 10.10.10.8 | **Live VM is 108**: fix before trusting `plan` |
| `dock-prod.tf` | dock-prod | 110 | 10.10.10.10 (+ 10.10.40.10 storage) | The live VM was installed by hand |

IPs are set statically through cloud-init in each file (`ip_config`).

---

## Upgrading the Provider

```bash
# Update version in providers.tf, then:
terraform init -upgrade
terraform plan   # review any resource changes caused by provider upgrade
```

Renovate will open a PR when a new `bpg/proxmox` provider version is released.
