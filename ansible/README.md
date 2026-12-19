---
tags: [area/ansible, type/readme]
---

# Ansible

Host configuration for every Linux host. A playbook moves a host towards the state in git; Semaphore on Athena runs them (it holds the SSH key and the SOPS key). Playbooks never apply on merge.

- **Every playbook** (what it does, which hosts, safe or not, last tested): [playbooks/README.md](playbooks/README.md). Retired ones: `playbooks/_sunset/`.
- **Semaphore templates** (in git, applied from git): [semaphore/README.md](semaphore/README.md).
- **On a timer:** started by the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`), or a systemd timer a playbook installs; all of them in [docs/Schedules.md](../docs/Schedules.md). Semaphore itself has no schedules.
- **By hand** (installing Ansible, making and copying SSH keys): [MANUAL.md](MANUAL.md).

## Run a playbook

Through Semaphore, when the playbook has a template. From the repo root:

```bash
z homelab
```

```bash
scripts/semaphore-run.sh TEMPLATE
```

From the Mac, preview first, then run it for one host. The inventory names Semaphore's key, so a run from the Mac names the Mac's:

```bash
z homelab
```

```bash
cd ansible
```

```bash
ansible-playbook playbooks/<path> --check --diff -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
```

```bash
ansible-playbook playbooks/<path> -l dock-prod -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
```

## Inventory

There is one: [`inventories/hosts.ini`](inventories/hosts.ini). It defines every host and every group a playbook targets (`docker`, `proxmox`, `mgmt`, `backup_servers`, `runners`, `tofu_vms`, …), many as `:children` aliases. Shared variables (ntfy topic, DNS server, domain) are in `inventories/group_vars/all.yaml`, per-host ones in `inventories/host_vars/`. The resolved inventory:

```bash
z homelab
```

```bash
cd ansible
```

```bash
ansible-inventory --graph
```

New VMs need nothing by hand: `opentofu/vms` puts the SSH keys in through cloud-init, `ubuntu/vm-base` (through the VM's own setup playbook) does the rest, and `ubuntu/ssh-baseline` re-applies the SSH settings (keys only) to every host weekly.

## Secrets

No Ansible Vault. Secrets are SOPS-encrypted files in the repo (`*.sops*`); `docker/sops-deploy` and the playbooks that need one decrypt it on the way to the host. How it works and how to add one: [docs/8-gitops](../docs/8-gitops/index.md) and [scripts/README.md](../scripts/README.md).

## Gotchas

- **Don't make a per-playbook inventory.** Add hosts and groups to `hosts.ini`. A group can't share a host's name (that's why Athena's group is `mgmt` and PBS's is `backup_servers`).
- **Don't redefine a shared variable in a playbook's `vars:`.** Play vars beat inventory vars, so a copy silently wins on every run ([how that went wrong](../docs/history/2026-10-22-ansible-overhaul.md)).
- **Limit a run to one host** with the template's Limit field or `-l`. `sops-deploy` and `compose-control` fail unless limited to a single host; `setup-monitor` and `setup-runner` refuse to run without `-l monitor` / `-l runner`.
- **A new playbook needs a row** in `playbooks/README.md`: CI fails otherwise (`scripts/ci/playbooks-index.sh`), and syntax-checks every playbook a PR touches.
