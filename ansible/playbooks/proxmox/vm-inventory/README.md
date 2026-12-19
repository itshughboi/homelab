---
tags: [area/ansible, type/readme]
---

# vm-inventory

Generates a full VM and container inventory report across all Proxmox nodes as a markdown table.

## What it does

Queries each node via `pvesh` and collects: node, VMID, name, status, CPU cores, RAM (MB), disk (GB), OS type, uptime. Saves output to `/tmp/pve-vm-inventory-<date>.md` on the Ansible controller (inside the Semaphore container when Semaphore runs it). Runs monthly through the Semaphore template `vm-inventory` (`ansible/semaphore/scheduled-jobs.tsv`).

## Run

```sh
scripts/semaphore-run.sh vm-inventory   # through Semaphore (template `vm-inventory`), from the repo root
(cd ansible && ansible-playbook playbooks/proxmox/vm-inventory/main.yaml)   # by hand from the Mac
cat /tmp/pve-vm-inventory-$(date +%F).md
```

## Use cases

- Before/after infrastructure changes to confirm the diff
- Living documentation of what's running and where
- Quick reference when planning VM migrations or resource allocations
