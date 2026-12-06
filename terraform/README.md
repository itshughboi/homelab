# Terraform

The folder keeps its old name. `pbs/` and `vms/` are run with OpenTofu (`tofu`); `talos/` and `proxmox/` were last initialised with Terraform (their lock files say so) and CI still checks those two with Terraform 1.9.

| Folder | What it does | Status |
|---|---|---|
| [`talos/`](talos/README.md) | The six Talos VMs on the mini-PC cluster (pve-srv-2/3/4) and the Talos install on them | Live: the cluster was built from it. State on the Mac, encrypted copy in git |
| [`pbs/`](pbs/README.md) | A Proxmox Backup Server VM from code, installed unattended; first target is the throwaway `pbs-test` | First slice: read its README for the status |
| [`vms/`](vms/README.md) | Ubuntu VMs on pve-srv-1 cloned from the 26.04 cloud-init template: `runner` (Gitea Actions), `monitor` next | Written; the runner is the first VM |
| [`proxmox/`](proxmox/README.md) | The Proxmox VMs Athena and dock-prod, cloned from template 9999 | Describes the VMs, but **has drift** and no shared state: read its README before any `apply` |
| [`_sunset/`](_sunset/README.md) | The k3s VMs (never built), the old PBS VM file (never applied), the BIND9 DNS workspace and UniFi as code (UniFi is set by hand) | Retired |

The rest of this page is about `proxmox/`.

**Before Terraform:** the VM template (ID 9999) must exist on the Proxmox node. It's built by the
Ansible playbook `ansible/playbooks/proxmox/vm-template-refresh/`, or by hand
([docs/2-proxmox/provisioning](../docs/2-proxmox/provisioning/README.md)). The API token setup is
in [`proxmox/README.md`](proxmox/README.md).

**Running it:**

```bash
cd terraform/proxmox
cp terraform.tfvars.example terraform.tfvars   # fill in the API token etc.; never commit it
terraform init
terraform plan                                  # read every line before applying
```

There's no shared Terraform state for `proxmox/`: it lives in `terraform.tfstate` on whichever machine last ran
it (gitignored). On a machine without that file, `plan` wants to **create** VMs that already
exist. Don't `apply` until `plan` shows only the change you intend.

Retired 2026-11-30: `_sunset/bind9/` (one DNS record through dynamic updates). DNS records are now a file, `network/dns/hughboi.cc.tsv`, applied by `scripts/dns-records.sh`.
