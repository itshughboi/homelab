---
tags: [area/opentofu, type/readme]
---

# OpenTofu

Every live folder here is run with OpenTofu (`tofu`) through `scripts/tofu.sh <folder> [plan|apply]`: it gets the state's secrets from SOPS, connects to the state, formats the code and shows a short plan. CI checks every live folder (`tofu fmt` and `validate`).

| Folder | What it does | State | Status |
|---|---|---|---|
| [`bootstrap/`](bootstrap/README.md) | Athena (VM 108), which runs the state database | Encrypted file in git | Live |
| [`vms/`](vms/README.md) | pve-srv-1: the Ubuntu 26.04 cloud-init template (9026), the VMs cloned from it (runner, monitor, unifi, edge, auth), and the VMs built by hand long ago, imported (dock-prod, tailscale-gateway) | Postgres, schema `vms` | Live |
| [`talos/`](talos/README.md) | The six Talos VMs on the mini-PC cluster (pve-srv-2/3/4) and the Talos install on them | Postgres, schema `talos` | Live: the cluster was built from it |
| [`pbs/`](pbs/README.md) | A Proxmox Backup Server VM from code, installed unattended | Postgres, schema `pbs` | Tested on a throwaway VM; the real PBS gets built with it on pve-nas |
| [`_sunset/`](_sunset/README.md) | The old stateless Athena/dock-prod descriptions (`proxmox/`), the k3s VMs (never built), the old PBS VM file, the BIND9 DNS workspace and UniFi as code | — | Retired |

Not in code yet: TrueNAS (105) and PBS (106) on pve-srv-1. Both move to pve-nas and are built there from code. Outside OpenTofu on purpose: VM start order (the `proxmox/vm-startup-order` playbook) and PCI or raw-disk passthrough (root only, `qm set`). Overview: [docs/2-proxmox/provisioning](../docs/2-proxmox/provisioning/README.md#opentofu).

## State

Decided 2026-12-08.

- **Where:** Postgres on Athena ([`apps/docker/tofu-state`](../apps/docker/tofu-state/README.md)), one schema per folder, with the `pg` backend's lock. One copy, so no machine can plan against an old one, and two runs can't write at once. The connection string comes from `PG_CONN_STR` (`scripts/tofu.sh`, Semaphore), never from the code.
- **Encrypted by OpenTofu** before it is written: AES-GCM with a key derived (PBKDF2) from `state_passphrase` in [`backend.sops.yaml`](backend.sops.yaml) (Athena and Mac age keys), passed in as `TF_VAR_state_passphrase`. Saved plans are encrypted the same way. The database and its backups only ever hold ciphertext.
- **Tier 0 is the exception.** Athena runs that database, so Athena can't be managed from it: `bootstrap/` keeps its state as the committed file `bootstrap/terraform.tfstate`, encrypted with the same key. Losing Athena means: restore it from PBS (or rebuild it from `bootstrap/` and `ansible/playbooks/ubuntu/setup-athena`), then the database from its dump. The network and the Proxmox hosts themselves are Tier 0 too, rebuilt by scripts and Ansible, not OpenTofu.
- **OpenTofu 1.10 or newer** everywhere (`required_version`): the `pg` backend's locking changed in 1.10, and older versions must not share the database.
- **Backups:** the database is dumped nightly by `athena-dumps` (age-encrypted, to dock-prod, then restic to TrueNAS); `bootstrap/terraform.tfstate` is in git, mirrored to GitHub.
- **Why not** the encrypted copy in git everywhere (no lock, a copy per machine), Gitea (no state backend: go-gitea/gitea#28750), S3 on TrueNAS (TrueNAS moves into OpenTofu itself), or a hosted service (not FOSS, state leaves the house).

History of the state (local files until 2026-12-08): [docs/history](../docs/history/2026-12-08-opentofu-state-to-postgres.md).

### Running it

- **From the Mac:** `scripts/tofu.sh <folder>` (plan), `scripts/tofu.sh <folder> apply` (plan, asks, applies). It opens an SSH tunnel to the database for the run.
- **From Semaphore** (on Athena, from main): template `opentofu-plan` (folder: bootstrap, vms, talos, pbs) shows what an apply would do; `opentofu-apply` plans and applies, and refuses a plan that destroys or replaces anything unless `allow_destroy=true`. Read the plan first (the PR, or `opentofu-plan`), merge, then apply. `bootstrap` is applied only from the Mac: its state is a committed file. Every run is in Semaphore's task history, with who started it.
- **Tokens:** never in the code or the state. `scripts/tofu.sh` decrypts the folder's Proxmox token into `PROXMOX_VE_API_TOKEN` for the run: the read-only one (`proxmox-plan.sops.yaml`, `tofu@pve!plan`, role `TofuPlan`: reads only, plus `VM.Config.Disk`, which Proxmox requires before it shows a VM's disks) for plans and drift checks, the one that may change VMs (`proxmox.sops.yaml`) only for apply. `bootstrap` uses `vms`'s. `talos` and `pbs` have one token each for now.
- **Drift:** the hourly drift check on Athena (`scripts/config-drift.sh`) plans `bootstrap` and `vms` with the read-only token; anything other than "No changes" for two hours is the `ConfigDrift` alert (`check="opentofu-vms"`). A new Ubuntu point release shows up there as a template to rebuild. Not checked: `talos` (its plan wants to write the talosconfig only the Mac keeps) and `pbs` (a test VM built and thrown away).

