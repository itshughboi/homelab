# vm-template-refresh

Downloads the current Ubuntu 26.04 (resolute) cloud image and builds the Proxmox cloud-init template **9026** (`ubuntu-2604-cloud`) on pve-srv-1.

## What it does

1. Downloads `resolute-server-cloudimg-amd64.img` from Ubuntu's cloud image site (checked against its SHA256SUMS)
2. Destroys the old template 9026, if there is one, and creates it again: 2 vCPU, 2 GB RAM, the image as a raw disk (20 GB) on `local-lvm`, a cloud-init drive, the card on `vmbr1`, serial console, user `hughboi`
3. Converts the VM to a template

OpenTofu clones it ([terraform/vms](../../../../terraform/vms/README.md)) and gives each VM its name, address, DNS and SSH keys through cloud-init. VMs already cloned are not touched by a refresh.

The old Ubuntu 24.04 template 9999, which the descriptions in `terraform/proxmox` refer to, is left alone.

## Run

From the Mac, in the repo root:

```sh
(cd ansible && ansible-playbook playbooks/proxmox/vm-template-refresh/main.yaml -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519)
```

## Notes

- Targets `pve-srv-1` only (group `proxmox_primary`): templates are per node
- The download is about 600 MB
