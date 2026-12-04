# cluster-update

Rolling `apt upgrade` + `pveupgrade` across all 4 Proxmox nodes, one at a time. Migrates VMs off a node before upgrading, reboots if needed, and waits for cluster rejoin before moving to the next node.

## What it does

For each node in inventory order (`ansible/inventories/hosts.ini` lists pve-srv-1 first, so pass an order or a limit, see Important):
1. Migrates all running VMs to other nodes
2. Runs `apt update && apt upgrade -y` + `pveupgrade`
3. Reboots if a new kernel was installed
4. Waits for the node to rejoin the Proxmox cluster
5. Moves to the next node

## Run

```sh
# By hand from the Mac (no Semaphore template exists for this playbook).
# Dry run (the default): skips apt, pveupgrade and the reboot.
(cd ansible && ansible-playbook playbooks/proxmox/cluster-update/main.yaml)

# For real. Only the mini-PC cluster (pve-srv-2/3/4); pve-srv-1 is standalone and not in this play.
(cd ansible && ansible-playbook playbooks/proxmox/cluster-update/main.yaml -e dry_run=false)
```

## Important

- Requires at least 2 nodes up so VMs have somewhere to migrate
- Snapshot VMs first: `(cd ansible && ansible-playbook playbooks/proxmox/snapshot-all-vms/main.yaml)`
- Node order: the playbook's old own inventory (pve-srv-4 → 3 → 2 → 1, primary last) is retired. The shared `ansible/inventories/hosts.ini` lists pve-srv-1 first, so limit the run (`-l pve-srv-4`, then 3, then 2) to keep that order.
- pve-srv-1 is a standalone Proxmox host, not a member of the pve-srv-2/3/4 cluster: its VMs have no other node to migrate to. Do not include it in a rolling run without reading the playbook first.
- If a node fails mid-upgrade, the playbook halts — remaining nodes are untouched

## Schedule

Run quarterly or when a security patch requires it. Always snapshot first.
