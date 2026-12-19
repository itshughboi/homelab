---
tags: [area/network, type/reference]
reviewed: 2026-12-18
---

# Le Potato (ns2)

A Libre Computer Le Potato (AML-S905X-CC, arm64, 2 GB RAM) outside Proxmox: the secondary BIND, `ns2`, `10.10.10.9` on Management. Built from `bootstrap/le-potato` and `ansible/playbooks/ubuntu/setup-potato-bind9`; how, and its state: [bootstrap/le-potato/README.md](../../../../../bootstrap/le-potato/README.md). Until 2026 it was the PXE host on VLAN 99 (netboot was dropped: [post-mortem](../../../../2-proxmox/provisioning/_sunset/Netboot/README.md)).
