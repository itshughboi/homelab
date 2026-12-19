---
tags: [area/opentofu, type/readme]
---

# opentofu/talos: the Talos cluster on the mini PCs

Builds the 6-node Talos cluster on the mini-PC Proxmox cluster (pve-srv-2/3/4, VLAN 30) with
[`bpg/proxmox`](https://registry.terraform.io/providers/bpg/proxmox) (VMs) and
[`siderolabs/talos`](https://registry.terraform.io/providers/siderolabs/talos) (machine config,
bootstrap, kubeconfig). Cilium and Argo CD come after, with the existing scripts.

**One source of truth with the scripts** (`talos/lab/`): the node list is `talos/lab/nodes.txt`,
the machine config is `talos/lab/patches/*.yaml` + `talos/lab/nodes/<node>.yaml`, the cluster
identity is `talos/lab/secrets.sops.yaml` (imported into OpenTofu once). Change those files, not
copies.

| File | What |
|---|---|
| `main.tf` | Reads nodes.txt; downloads the Talos **nocloud** ISO to each host; one VM per node (q35/OVMF, OS disk + Longhorn disk on workers, VLAN 30, fixed MAC, **static IP via cloud-init**, start order; a second NIC on VLAN 40 for TrueNAS NFS only) |
| `talos.tf` | Cluster secrets (imported), per-node machine config from the patch files, apply, etcd bootstrap; the talosconfig is an output, written out by hand (below; the kubeconfig comes from bootstrap.sh) |
| `variables.tf` | Proxmox endpoint, host map, VM sizes, VLAN, gateway, DNS |
| `proxmox.sops.yaml` | API token for `terraform@pve` (SOPS: homelab + Mac keys) |
| `state.tf` | Where the state is: Postgres on Athena, schema `talos`, encrypted by OpenTofu. It holds the cluster's keys, so a local state file is never committed |

## Why these choices

- **nocloud ISO + cloud-init IP:** a fresh Talos VM needs an address before it has a config. VLAN 30
  has no DHCP by design, so Proxmox's cloud-init drive gives each VM its static IP in maintenance
  mode; Talos then installs with the metal installer and the same IP from its machine config.
- **Secrets imported, not generated:** the scripts and OpenTofu must produce the same cluster. The
  import records `talos_version = "v1.3"`; it's in `ignore_changes`, because changing it would
  regenerate every certificate and key.
- **Ansible isn't used for Talos:** Talos has no SSH or shell, only its API. Ansible manages the
  Proxmox hosts (`ansible/playbooks/proxmox/`).

## Sizes (3 hosts, 30 GiB each)

| Node | vCPU | Memory | Disks | Host |
|---|---|---|---|---|
| cp1, w1 | 2 / 4 | 6 / 20 GiB | 32 / 32 + 100 GB | pve-srv-2 |
| cp2, w2 | 2 / 4 | 6 / 20 GiB | 32 / 32 + 100 GB | pve-srv-3 |
| cp3, w3 | 2 / 4 | 6 / 20 GiB | 32 / 32 + 100 GB | pve-srv-4 |

Each host: one control plane + one worker, 26 of 30 GiB to VMs, so one host down costs one etcd
member and one worker. Control planes ran at 64-76% of 4 GiB on the test build (etcd grows), hence
6 GiB. Until 2026-11-07 (pve-srv-4 out) it ran on two hosts: cp1 + cp3 + w1 (14 GiB) on srv-2,
cp2 + w2 + w3 (10 GiB) on srv-3.

Changing a VM's host recreates it. On a cluster with data you keep, move one node at a time:
drain it, and for a control plane `talosctl etcd leave` first; wait for Longhorn to be healthy in
between. The move to three hosts was done as a full rebuild instead (the Longhorn data was
disposable).

## Build (or rebuild)

```bash
cd opentofu/talos
tofu init
# once per fresh state: the cluster identity from git
T=$(mktemp -d); sops -d ../../talos/lab/secrets.sops.yaml > $T/s.yaml
tofu import talos_machine_secrets.this $T/s.yaml; rm -rf $T
tofu plan        # expect: N to add, 0 to change (never a change on talos_machine_secrets)
tofu apply
tofu output -raw talosconfig > ../../talos/lab/rendered/talosconfig && chmod 600 ../../talos/lab/rendered/talosconfig
cd ../../talos/lab && scripts/bootstrap.sh     # Cilium, LB pool, health, read-only talosconfig
cd ../.. && apps/kubernetes/talos/deploy.sh    # Argo CD + everything else from git
```

A rebuild from scratch: destroy the VMs (`tofu destroy -target`
the VMs, or `qm destroy` by VM ID), then `apply` again; the secrets stay the same.

## Where to run it

Plans and applies of this folder run **on Athena** (`ssh -t athena 'cd ~/homelab && scripts/tofu.sh talos apply'`) or from Semaphore's `opentofu-apply` template with folder `talos`, not from the Mac: the workers' Talos API only accepts the nodes' VLAN, Management (Athena) and pods (`talos/lab/patches/worker.yaml`), so a run from the Mac changes the VMs and the control planes and times out on the workers (2026-12-08). A fresh build is the exception: nodes in maintenance mode have no firewall yet. The hourly drift check plans it on Athena too (`opentofu-talos`).

A talosconfig where you need one (the Mac's, for `talosctl` and the lab scripts): `scripts/tofu.sh talos output talosconfig talos/lab/rendered/talosconfig`.

## State

In Postgres on Athena, schema `talos`, encrypted by OpenTofu ([`state.tf`](state.tf); the design: [../README.md](../README.md#state)). `scripts/tofu.sh talos` (plan) and `scripts/tofu.sh talos apply` connect to it for you: nothing to restore before a run or to commit after one. Moved there from the encrypted copy in git on 2026-12-08.

## Token

`terraform@pve!tf`, role `Terraform` on `/` (VM create/config/power, cloud-init, ISO download,
datastore space, SDN use, guest-agent audit; no user or permission management). Rotate:

```bash
ssh root@10.10.10.2 pveum user token remove terraform@pve tf
# then re-create it and re-encrypt proxmox.sops.yaml (same command as when it was created, in git history)
```
