---
tags: [area/opentofu, type/readme]
---

# opentofu/vms: pve-srv-1's VMs from code

Every VM on pve-srv-1 except TrueNAS and PBS (they move to pve-nas and get built there), plus the template the new ones are cloned from. Run with **OpenTofu** (`tofu`) from the Mac. Same state pattern as `../pbs` and `../talos`.

| File | What | How it got here |
|---|---|---|
| `template.tf` | The Ubuntu 26.04 cloud-init template **9026** | Built by OpenTofu from Ubuntu's cloud image (until 2026-12-07 by a playbook) |
| `main.tf` + `variables.tf` | **runner** (111), **monitor** (112), **unifi** (113), **edge** (114) and **auth** (116): cloned from the template, set up by cloud-init and the playbooks | Built by OpenTofu |
| `imported.tf` | **Athena** (108), **dock-prod** (110), **tailscale-gateway** (1000) | Built by hand long ago, imported on 2026-12-07 |

| VM | ID | Address | MAC | Size | What for |
|---|---|---|---|---|---|
| runner | 111 | 10.10.10.11 | BC:24:11:10:10:11 | 4 vCPU, 4 GiB, 60 GiB | Gitea Actions runner (CI jobs) |
| monitor | 112 | 10.10.10.12 | BC:24:11:10:10:12 | 4 vCPU, 6 GiB, 20 GiB + 60 GiB data disk | Central monitoring (Prometheus, Alertmanager, Grafana, Loki) |
| unifi | 113 | 10.10.10.13 | BC:24:11:10:10:13 | 2 vCPU, 4 GiB, 40 GiB | The UniFi controller (UniFi OS Server) |
| edge | 114 | 10.10.10.14 | BC:24:11:10:10:14 | 2 vCPU, 2 GiB, 20 GiB | The front door: Traefik only, routes from a file in git (Roadmap Phase 4). Every `hughboi.cc` name points at it since 2026-12-15 |
| auth | 116 | 10.10.10.16 | BC:24:11:10:10:16 | 2 vCPU, 3 GiB, 20 GiB + 10 GiB data disk | Sign-in and secrets: Pocket ID, oauth2-proxy, Vaultwarden (Roadmap Phase 4). Being built; they still run on dock-prod |
| torrent | 910 | 10.10.90.10 (Torrent, VLAN 90) + 10.10.40.90 (Storage) | BC:24:11:10:90:10, BC:24:11:10:40:90 | 2 vCPU, 4 GiB, 30 GiB | Downloads: the Reddit and YouTube archivers today, qBittorrent through Mullvad later; files go to TrueNAS over its Storage card |
| athena | 108 | 10.10.10.8 | BC:24:11:8D:65:48 | 2 vCPU, 6 GiB, 50 GiB | BIND9, Gitea, Semaphore |
| dock-prod | 110 | 10.10.10.10 | BC:24:11:7B:A0:62 (+ BC:24:11:2F:9F:4A) | 8 vCPU, 12 GiB fixed, 600 GiB, Arc A380 | What is left of Docker production: Jellyfin, both Immich instances (the Arc GPU), restic, the Traefik behind the edge; retiring (Roadmap Phase 4) |
| tailscale-gateway | 1000 | 10.10.80.10 | BC:24:11:A6:AA:B1 | 2 vCPU, 2 GiB, 15 GiB | Tailscale subnet router (VLAN 80) |

New VMs follow the IP plan in [docs/1-networking/Network-Map.md](../../docs/1-networking/Network-Map.md): the last number of the address is the VM's number, VM ID = 100 + it, and the MAC ends in it. The DNS name is in `network/dns/hughboi.cc.tsv` and the UniFi reservation in `network/unifi/clients.tsv`. (The imported VMs are older than that rule.)

## The token (once, and after it changes)

From the Mac, in the repo root:

```sh
scripts/pve-tofu-token.sh --apply vms
```

It keeps the role `Tofu` up to date (clone, configure and power VMs, cloud-init, upload images), gives the user the role `TofuImages` on the storage `local` alone (replacing the template's image deletes the old file, which needs `Datastore.Allocate` there), turns on the content type `import` on the storage `local` (for the template's image), and makes the token `tofu@pve!vms` if it's missing, written encrypted to `opentofu/vms/proxmox.sops.yaml`. Commit that file if it changed.

## Plan and apply

From the repo root on the Mac:

```sh
scripts/tofu.sh vms          # plan: a short summary of what would change
scripts/tofu.sh vms apply    # plan, summary, asks, applies that exact plan, saves the encrypted state
```

The script restores the encrypted state if this Mac has none (or an older one), and after an apply encrypts it again and stages it in git: commit it with the change. Read the summary before saying yes: it must never replace or destroy a running VM (the imported ones refuse to). The full plan is in `tfplan.txt` here. By hand, without the script: `tofu init`, `tofu plan`, `tofu apply`, then the State commands below.

## The template

`template.tf` uploads one dated build of Ubuntu's 26.04 release image (`ubuntu_image_base` in `variables.tf`, a `release-YYYYMMDD` folder) and builds template 9026 from it. The image's checksum, read from that build's `SHA256SUMS` at plan time, is part of its file name. To refresh the template, set `ubuntu_image_base` to a newer folder from https://cloud-images.ubuntu.com/releases/26.04/ and apply: the plan shows the image and the template being replaced. VMs already cloned are full copies and are not touched (`main.tf` ignores their clone source). It is pinned so the hourly drift check stays quiet when Ubuntu publishes a build.

The image travels from the Mac to pve-srv-1 through the API (about 600 MB), so the token needs no host-wide rights.

## The imported VMs

`imported.tf` describes Athena, dock-prod and tailscale-gateway as they run. OpenTofu manages their CPU, memory, disks, network and options; it can't rebuild them (their OS was installed by hand), so `prevent_destroy` stops any plan that would replace or destroy one. A rebuild is a restore from PBS.

- **Changes that need a restart** (memory, CPU) are left pending in Proxmox (`reboot_after_update = false`): stop and start the VM at a time you choose (Proxmox UI, or `qm shutdown <id> && qm start <id>` on pve-srv-1).
- **Not managed here** (`ignore_changes`): the start order (needs `Sys.Modify` on `/`; set by the `ansible/playbooks/proxmox/vm-startup-order` playbook from `ansible/inventories/host_vars/pve-srv-1.yaml`), dock-prod's GPU passthrough (root only; `qm set 110 --hostpci0 0000:2d:00`), and Athena's cloud-init (it ran once).

## After a new VM is up

The VM goes into the Ansible inventory (`ansible/inventories/hosts.ini`) and its start order into `ansible/inventories/host_vars/pve-srv-1.yaml` (applied by `proxmox/vm-startup-order`). Then its playbooks:

- **runner:** `ubuntu/setup-runner` (the shared base `ubuntu/vm-base`, then the CI cleanup timer), then the runner itself: [apps/docker/gitea-runner/README.md](../../apps/docker/gitea-runner/README.md#build-or-rebuild).
- **edge:** `ubuntu/setup-edge` (the shared base, then a checkout of this repo with a read-only deploy key, repo-sync and the firewall in front of its published ports), then its Traefik stack deploys like any Docker service.
- **auth:** `ubuntu/setup-auth` (the same, with its data disk at `/home/hughboi/data`), then its stacks deploy like any Docker service.
- **monitor:** `ubuntu/setup-monitor` (the shared base with the data disk at `/home/hughboi/data`, then a checkout of this repo with a read-only deploy key and repo-sync), then its stack deploys like any Docker service.
- **torrent:** on the Torrent network, not in the shared base (it would point DNS at BIND, which that network can't reach): `ubuntu/setup-torrent`, [ansible/playbooks/ubuntu/setup-torrent/README.md](../../ansible/playbooks/ubuntu/setup-torrent/README.md).
- **unifi:** `ubuntu/setup-unifi` (the shared base without Docker, then Podman and Ubiquiti's UniFi OS Server installer): [ansible/playbooks/ubuntu/setup-unifi/README.md](../../ansible/playbooks/ubuntu/setup-unifi/README.md).

## Growing a data disk

While the VM runs, no reboot: raise `data_disk` in `variables.tf`, `tofu apply` (it resizes scsi1), then on the VM `sudo resize2fs /dev/disk/by-id/scsi-0QEMU_QEMU_HARDDISK_drive-scsi1`. Raise any size cap that follows the disk (Prometheus's `--storage.tsdb.retention.size`).

## State

In Postgres on Athena, schema `vms`, encrypted by OpenTofu ([`state.tf`](state.tf); the design: [../README.md](../README.md#state)). `scripts/tofu.sh vms` (plan) and `scripts/tofu.sh vms apply` connect to it for you: nothing to restore before a run or to commit after one. Moved there from the encrypted copy in git on 2026-12-08.

## Adding a VM

Add an entry to `vms` in `variables.tf` (number, address and MAC by the rule above), its DNS record and UniFi reservation, and get the reservation applied before the VM exists (see the first note below). Then `tofu plan` (expect exactly one to add) and `tofu apply`. Removing an entry destroys that VM: `tofu plan` shows it first.

## Notes

- **A new VM's first boot runs on DHCP, and its base run reboots it once.** Ubuntu 26.04's initrd brings the network card up as `ens18` before cloud-init runs, Proxmox's cloud-init names it `eth0` by MAC, and a card that is up cannot be renamed. So the static address only takes effect when `ubuntu/vm-base` re-applies the network config, and until then the VM has whatever DHCP gives it: with the reservation in `network/unifi/clients.tsv` applied first, that is the right address. `ubuntu/vm-base` then reboots a VM that has never rebooted, which clears the failed network wait the first boot leaves behind (otherwise `HostSystemdUnitFailed` fires for as long as the VM stays up) and proves it boots on its static config. Later boots are not affected. The lasting fix would be a template image that boots with `net.ifnames=0`; the template here is Ubuntu's image untouched.
- cloud-init runs once. A change to the address, DNS or keys in this file does not reach a running VM (`ignore_changes`): change it with a playbook, or rebuild the VM.
- No guest agent in a fresh cloud image, so it is off for the cloned VMs (an apply would otherwise wait for it); the playbooks install it.
- CI checks this folder: `tofu fmt` and `validate` (no state, no credentials).
