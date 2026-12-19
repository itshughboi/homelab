---
tags: [area/overview, type/reference]
---

# Quickstart: the rebuild on one screen

A summary of [BUILD.md](BUILD.md), same phases, same order. The commands, warnings and checks are in BUILD.md; this page only says what each phase is for. If the two ever disagree, BUILD.md wins.

**Fast path:** if pve-srv-1's PBS and TrueNAS disks survived, do 1, 2 and 4, restore Athena (108) in 5, run 6, then restore dock-prod (110), the monitor (112) and the Tailscale gateway (1000) from PBS; the Talos VMs are in PBS too (namespace `talos`), or the cluster is rebuilt from git with `opentofu/talos` (the volumes then come back from its own backups on TrueNAS) ([Restore or rebuild?](BUILD.md#restore-or-rebuild)).

| Phase | What it does | Done when |
|---|---|---|
| [Before you start](BUILD.md#before-you-start) | Laptop tools, `homelab-mac` SSH key, **age private key**, Cloudflare token, Proxmox ISO, repo cloned from the private GitHub copy (`itshughboi/homelab-mirror`) | `sops -d` of any `.env.sops` works on the laptop |
| [1 · Network](BUILD.md#phase-1--network-unifi) | UniFi from `network/unifi/` with `scripts/unifi-*.sh`: VLANs, DHCP, Wi-Fi, firewall rules (keep `MGMT → MGMT ANY`); trunk ports by hand | `ping 10.10.10.254` works; guest Wi-Fi can't reach `10.10.10.10` |
| [2 · Proxmox on pve-srv-1](BUILD.md#phase-2--proxmox-on-pve-srv-1) | Install from its own ISO, repositories, network bridges by hand, `ssh-baseline`, `node-exporter`, GPU passthrough, certificate | `https://10.10.10.1:8006` loads; `vmbr1.40` exists |
| [3 · Mini PCs + cluster](BUILD.md#phase-3--mini-pcs-and-their-proxmox-cluster) | pve-srv-2/3/4 via [bootstrap](../bootstrap/README.md) (USB stick + answer server), `repos`, `network-setup`, `pvecm create` / `pvecm add`, certificates, Tailscale | `pvecm status`: Quorate, the three mini PCs (pve-srv-1 stays standalone) |
| [4 · Storage](BUILD.md#phase-4--storage-truenas-and-pbs) | TrueNAS VM 105 by hand (pool `The Archive`); PBS VM 106 by hand from the PBS ISO, added to Proxmox (the `ansible/playbooks/proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`)), backup jobs and retention from `proxmox/` | Both UIs load; `pbs` storage active |
| [5 · Athena](BUILD.md#phase-5--athena-dns-git-semaphore-secrets) | Restore VM 108, or a VM by hand + `scripts/tofu.sh bootstrap apply` + `setup-athena` and the data from its dumps; put the age key back; push the repo to Gitea; runner + secrets; Semaphore (templates from git); DNS records. Before OpenTofu: Athena holds its state | `dig @10.10.10.8 athena.hughboi.cc`; a Semaphore task runs |
| [6 · OpenTofu](BUILD.md#phase-6--opentofu-the-template-and-the-vms) | OpenTofu token (`scripts/pve-tofu-token.sh --apply vms`), then `scripts/tofu.sh vms apply`: template 9026 from Ubuntu's cloud image, the runner and monitor VMs; `setup-runner`, and the monitor restored from PBS (or `setup-monitor`) | VM 9026 is a template; `scripts/tofu.sh bootstrap` and `vms` show no changes |
| [7 · dock-prod](BUILD.md#phase-7--dock-prod-traefik-and-apps) | Restore VM 110 (fresh build not done yet); services in order via `sops-deploy`; alerts + Proxmox notifications | Traefik serves `*.hughboi.cc`; uptime checks green; dead man's switch up |
| [8 · Tailscale](BUILD.md#phase-8--remote-access-the-tailscale-gateway) | Restore VM 1000 or build it | Proxmox UI reachable over Tailscale |
| [9 · Talos](BUILD.md#phase-9--talos-kubernetes-mini-pcs) | [9-talos](9-talos/index.md): opentofu/talos → Talos → Cilium → Longhorn (restore volumes first) → Argo CD | 6 nodes Ready; Argo CD all Synced |
| [10 · Talos on the mini PCs](BUILD.md#phase-10--talos-on-the-mini-pcs-done-it-is-phase-9) | Done: Phase 9 builds it, 1 control plane + 1 worker per mini PC ([Roadmap Phase 2](Roadmap.md#phase-2-the-mini-pc-cluster-pve-srv-234)) | – |
| [11 · Prove the backups](BUILD.md#phase-11--prove-the-backups) | Restore one VM, one Longhorn volume, one restic file ([Backup-Recovery](Backup-Recovery.md)) | Each restore works |

Addresses after the build: [BUILD.md, "Done"](BUILD.md#done-where-things-are).
