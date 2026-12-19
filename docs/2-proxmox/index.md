---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# 2. Proxmox

The virtualization platform: installing Proxmox on the nodes and running the hypervisor.

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 2 (Proxmox on pve-srv-1)** and **Phase 3 (mini PCs and their cluster)**: right after the network (folder 1).

| Area | Contents |
| --- | --- |
| [provisioning/](provisioning/README.md) | Node install, cluster formation, VM template (Ansible playbook), OpenTofu, VM sizes |
| [provisioning/Overview.md](provisioning/Overview.md) | Why nodes install from one USB stick + an answer server |
| [pve/](pve/README.md) | Running the hosts: what is configured from git, sign-in, VM start order, interfaces, Corosync, root password, cloud-init, passthrough, disk growth |

**Today (2026-12-18):** pve-srv-1 runs every server VM (Athena, edge, auth, monitor, runner, unifi, dock-prod while it lasts, TrueNAS, PBS, the Tailscale gateway, the torrent VM) and stays standalone. The three mini PCs (pve-srv-2/3/4) got Proxmox from one USB stick and an answer server on pve-srv-1 ([bootstrap runbook](../../bootstrap/README.md)): pve-srv-2 and pve-srv-3 on 2026-10-24, pve-srv-4 on 2026-11-07. They form their own cluster (`homelab`) and host the Talos cluster: 6 VMs built from code ([opentofu/talos](../../opentofu/talos/README.md)), one control plane + one worker per mini PC.

Retired install and template methods (netboot/PXE, Ventoy, MAAS, Packer, a QDevice): see the [index of retired pages](../_sunset/index.md).
