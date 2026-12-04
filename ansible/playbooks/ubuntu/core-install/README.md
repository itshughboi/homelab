### Running Playbook

1. From the Mac, in the repo (no Semaphore template exists for this playbook). It installs `prometheus-node-exporter`, `nfs-common` and `qemu-guest-agent` on the `docker` group (dock-prod, Athena):
```
(cd ansible && ansible-playbook playbooks/ubuntu/core-install/install.yaml)
```
The inventory, the key and the shared variables come from `ansible/ansible.cfg` and `ansible/inventories/`; the per-playbook `inventory.ini` is retired (`ansible/playbooks/_sunset/old-inventories`).
