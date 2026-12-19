---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Le Potato: ns2, the secondary DNS

A Libre Computer Le Potato (AML-S905X-CC, arm64, 2 GB) running Ubuntu Server, outside Proxmox, as the second BIND (`docs/1-networking/DNS-Design.md`, phase 6). Address `10.10.10.9` (`ns2.hughboi.cc`), Management network. It holds no data: the zones come from Athena.

## Build or rebuild

1. Download Ubuntu Server for the AML-S905X-CC from Libre Computer, then write the card: `bootstrap/le-potato/prepare-sd.sh <image.img.xz> <disk>` (asks before it writes). It sets the user `hughboi` with the two admin keys, no password login, hostname `ns2`, address `10.10.10.9`.
2. Card in, cable to a Management port, power on. After a few minutes `ssh hughboi@10.10.10.9` works.
3. From the Mac: `(cd ansible && ansible-playbook playbooks/ubuntu/setup-potato-bind9/main.yaml -l ns2)`: SSH baseline, DNS client, Docker, node exporter.
4. Semaphore template `bind9-secondary-deploy`: Unbound, BIND, the zone copies, and its checks.

If the image has no cloud-init (the script says so), the first login is by hand: [MANUAL.md](MANUAL.md).

## Keep in mind

- The admin keys come from `opentofu/vms/variables.tf`: a new key there reaches ns2 at its next rebuild, or by `playbooks/ubuntu/add-ssh-key.yaml`.
- Until the DNS address (`10.10.10.53`, phase 6) exists, nothing asks ns2: it copies the zones and can be checked with `dig @10.10.10.9`.
