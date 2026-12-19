---
tags: [area/ansible, type/history]
---

# 2026-10-22: Ansible overhaul (what changed and why)

Moved from `ansible/README.md`. The rules that came out of it are in that README under Gotchas.

- **One inventory, for real:** the leftover per-playbook inventories (ubuntu/update, core-install, hardening, proxmox) moved to `playbooks/_sunset/old-inventories/`; the Proxmox group vars moved to `inventories/group_vars/proxmox.yaml`. Groups `athena`/`pbs` renamed `mgmt`/`backup_servers` (they clashed with the host names; Ansible warned on every run). No inventory warnings now.
- **`ntfy_url` defined once** (`group_vars/all.yaml`) instead of in 25 playbooks. The Vaultwarden playbooks' n8n trigger topic is now `vaultwarden_ntfy_url` (it used to override every run on dock-prod).
- **Retired** (`playbooks/_sunset/`, each with a reason): RKE2, Docker Swarm, netboot.xyz, UniFi (configured by hand), Portainer/Traefik installers, a duplicate update playbook, `backup-verify` (never worked: wrong datastore, Velero/k3s checks; replaced by alerts on the backup metrics), `ubuntu/hardening` (its UFW default-deny would have blocked BIND and the exporters).
- **Fixed:** connectivity-matrix and bandwidth (used facts of hosts not in the run), k3s-upgrade (same), setup-athena (repo path), vaultwarden backup-validation (`--check` run), check-ssh-config (Proxmox root-by-key is correct; renamed sshd option).
- **New: `ubuntu/ssh-baseline`** (keys only, no X11, 4 attempts) and **applied** to dock-prod, Athena and pve-srv-1: dock-prod and pve-srv-1 accepted **passwords** over SSH before (Ubuntu's cloud-init drop-in turns it on). Checked afterwards: Mac key, Semaphore key and root-by-key on Proxmox all work; passwords are refused; the SSH audit reports 0 findings.
- **Tested:** every live playbook syntax-checks; reports ran for real, config playbooks ran with `--check` (results per playbook in the index). CI now syntax-checks all of them on every PR.
- `ansible.cfg`: quiet interpreter discovery, YAML output, SSH pipelining (faster), no retry files.
