# terraform/vms: Ubuntu VMs on pve-srv-1 from code

The small Ubuntu VMs on pve-srv-1, each cloned from the Ubuntu 26.04 cloud-init template and set up at first boot by cloud-init: name, address, DNS and the user `hughboi` with the Mac's and Semaphore's keys. Everything inside the VM after that is done by playbooks. Run with **OpenTofu** (`tofu`). Same state pattern as `../pbs` and `../talos`.

| VM | ID | Address | MAC | Size | What for |
|---|---|---|---|---|---|
| runner | 111 | 10.10.10.11 | BC:24:11:10:10:11 | 4 vCPU, 6 GiB, 60 GiB | Gitea Actions runner (CI jobs), moved off Athena |
| monitor | 112 | 10.10.10.12 | BC:24:11:10:10:12 | 4 vCPU, 6 GiB, 20 GiB + 60 GiB data disk | Central monitoring (Prometheus, Alertmanager, Grafana, Loki), moved off dock-prod |

The numbers follow the IP plan in [docs/1-networking/Network-Map.md](../../docs/1-networking/Network-Map.md): the last number of the address is the VM's number, VM ID = 100 + it, and the MAC ends in it. The DNS name is in `network/dns/hughboi.cc.tsv` and the UniFi reservation in `network/unifi/clients.tsv`.

## Before the first apply (once)

1. **The template.** Ubuntu 26.04 cloud-init template 9026 on pve-srv-1, from the playbook. From the Mac, in the repo root:

   ```sh
   (cd ansible && ansible-playbook playbooks/proxmox/vm-template-refresh/main.yaml -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519)
   ```

   Re-run it now and then for a fresher image; VMs already cloned are not touched.

2. **The API token.** From the Mac, in the repo root. It adds `VM.Clone` and `VM.Config.Cloudinit` to the role `Tofu` and makes the token `tofu@pve!vms`, written to `terraform/vms/proxmox.sops.yaml` (encrypted). Commit that file.

   ```sh
   scripts/pve-tofu-token.sh --apply vms
   ```

## Build

From the Mac:

```sh
cd terraform/vms
tofu init
tofu plan     # expect: 1 to add (the new VM), nothing else
tofu apply
```

About a minute later the VM answers: `ssh runner` (the name is in `~/.ssh/config`) or `ssh hughboi@10.10.10.11`.

Then save the state (below) and commit it with `.terraform.lock.hcl`.

## After the VM is up

The VM is in the Ansible inventory (`ansible/inventories/hosts.ini`) and its start order on host boot in `ansible/inventories/host_vars/pve-srv-1.yaml` (applied by `proxmox/vm-startup-order`). Then its playbooks:

- **runner:** `ubuntu/setup-runner` (the shared base `ubuntu/vm-base`, then the CI cleanup timer), then the runner itself: [apps/docker/gitea-runner/README.md](../../apps/docker/gitea-runner/README.md#build-or-rebuild).
- **monitor:** `ubuntu/setup-monitor` (the shared base with the data disk at `/home/hughboi/data`, then a checkout of this repo with a read-only deploy key and repo-sync), then its stack deploys like any Docker service.

## Growing a data disk

While the VM runs, no reboot: raise `data_disk` in `variables.tf`, `tofu apply` (it resizes scsi1), then on the VM `sudo resize2fs /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1`. Raise any size cap that follows the disk (Prometheus's `--storage.tsdb.retention.size`). Save the state afterwards (below).

## State

The real state stays on the Mac (git-ignored); an encrypted copy goes into git after every apply.

```sh
sops -e --input-type json --output-type json --filename-override terraform.tfstate.sops.json terraform.tfstate > terraform.tfstate.sops.json   # save
sops -d terraform.tfstate.sops.json > terraform.tfstate && chmod 600 terraform.tfstate        # restore
```

## Adding a VM

Add an entry to `vms` in `variables.tf` (number, address and MAC by the rule above), its DNS record and UniFi reservation, then `tofu plan` (expect exactly one to add) and `tofu apply`. Removing an entry destroys that VM: `tofu plan` shows it first.

## Notes

- cloud-init runs once. A change to the address, DNS or keys in this file does not reach a running VM (`ignore_changes`): change it with a playbook, or rebuild the VM.
- No guest agent in the fresh image, so it is off here (an apply would otherwise wait for it); the playbooks install it.
- CI does not check this folder yet (the CI job runs Terraform 1.9 on `proxmox` and `talos`; it moves to OpenTofu with the migration issue).
