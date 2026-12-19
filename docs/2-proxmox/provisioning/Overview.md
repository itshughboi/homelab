---
tags: [area/proxmox, type/reference]
reviewed: 2026-12-18
---

# Provisioning overview: how nodes get Proxmox

> **Doing an install?** Steps are in [the bootstrap runbook](../../../bootstrap/README.md). This page is the *why*.

## The method

**One USB stick, written with `dd`, holding a generic Proxmox auto-installer. At boot it asks an answer server on pve-srv-1 for its config, by MAC.** It installs onto the node's NVMe and comes back on its static management IP. Then Ansible (network, cluster, updates) and OpenTofu (VMs) take over.

- **GitOps:** each node's config is a file in git (`bootstrap/answers/`). Changing a node is a commit, never a re-flashed stick.
- **Few dependencies:** the server runs on pve-srv-1 itself, from the repo copy on its disk, with `python3` (ships with Proxmox). Installs work with every VM down.
- **No cable moves:** the static IP comes from the answer file, so the node installs on its permanent trunk port (VLAN 10).

## Methods compared

| Method | How it boots | Verdict |
|---|---|---|
| **USB stick (`dd`) + answer server** | Stick boots the installer as a real disk; answer fetched by MAC over HTTP | ✅ **In use** |
| Per-node ISO, written with `dd` | Answer baked into the node's own ISO | Kept for one case: [reinstalling pve-srv-1](../../../bootstrap/per-node-iso/README.md), which can't serve its own answers |
| Ventoy USB | Boot menu of ISOs on one stick | ❌ Installer couldn't find its media: [post-mortem](_sunset/Ventoy.md) |
| netboot.xyz (PXE) | DHCP → iPXE → installer over the network | ❌ Interactive menu, not a pipeline; ISO-as-initrd never worked: [post-mortem](_sunset/Netboot/README.md) |
| MAAS | DHCP → MAAS PXE → image to disk | ❌ Needs IPMI/BMC and heavy infra: [evaluation](_sunset/MAAS.md) |
| BMC / IPMI virtual media | Mount the ISO remotely | N/A: consumer mini PCs have no BMC |
| Manual click-through | Stock ISO | Last resort only (the runbook's *When it goes wrong*) |

The thread through the failures: **anything that hands the installer its ISO some way other than as a real disk breaks it.** Writing the ISO straight to a stick avoids that, and the answer server keeps the config in git.

Everything retired is kept, with its how-to and why it failed, under [`bootstrap/_sunset/`](../../../bootstrap/_sunset/README.md) and [`docs/_sunset/`](../../_sunset/index.md).
