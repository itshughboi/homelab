---
tags: [area/athena, type/reference]
reviewed: 2026-12-18
---

# Ansible and Semaphore

How configuration management runs. What each playbook does: [`ansible/playbooks/README.md`](../../ansible/playbooks/README.md) (CI fails a PR that adds a playbook without a row there). How the folder is laid out (one inventory, shared variables, retired playbooks): [`ansible/README.md`](../../ansible/README.md).

## Where a run starts

Every playbook is also a Semaphore template (`ansible/semaphore/templates.json`, applied with `scripts/semaphore-templates.sh --apply`; the few without one are in `ansible/semaphore/no-template.tsv`). Semaphore on Athena runs them with its own SSH key (the Proxmox hosts and PBS accept it only from Athena: `ansible/playbooks/proxmox/automation-key`). A run starts in one of four ways:

| Start | What | Where it is defined |
|---|---|---|
| A merge | Docker deploys (`sops-deploy`, `bind9-deploy`), and the few playbooks mapped to the files they apply (DNS records, Tailscale policy, UniFi firewall, Proxmox backup jobs, the CI image). No other playbook ever runs on merge | `apps/docker/deploy-targets.txt`, `scripts/apply-on-merge.sh`, started by merge-watch on Athena after CI is green ([Deploy on merge](../6-docker/Deploy-On-Merge.md)) |
| A timer | The weekly, monthly and quarterly jobs | `ansible/semaphore/scheduled-jobs.tsv`, started by the scheduled-jobs timers on Athena; a failure pings ntfy `ci` ([Schedules.md](../Schedules.md)) |
| By hand | Anything else | Semaphore's UI, or `scripts/semaphore-run.sh <template>` from the Mac |
| From the Mac, before Semaphore exists | `setup-athena`, and a new host's first `ssh-baseline` | `cd ansible && ansible-playbook playbooks/<path> -l <host>` |

Semaphore itself has no schedules and nothing configured only in its UI: templates come from git, and its database is backed up nightly ([Backup-Recovery.md](../Backup-Recovery.md)).

## Rules

- **Check first.** A config playbook is run with `--check --diff` before it is run for real, and is safe to re-run: it changes only what differs.
- **Secrets** come from SOPS files, decrypted on the controller with `no_log: true` ([sops-secrets.md](../8-gitops/sops-secrets.md#ansible-and-opentofu-secrets)).
- **Host keys are checked** against `ansible/known_hosts`; a rebuilt host's new key goes in with `scripts/known-hosts.sh` before Semaphore will talk to it.
- **Not everything is Ansible.** UniFi (`network/unifi/`), Tailscale (`network/tailscale/`), DNS records (`network/dns/`), TrueNAS (`storage/truenas/`) and the Proxmox and PBS jobs (`proxmox/`) are files applied by their own scripts through each system's API; VMs are OpenTofu; the Talos cluster is Argo CD. A playbook applies what is specified elsewhere rather than defining it again.

## What the playbooks manage

| Area | Playbooks | The spec |
|---|---|---|
| A new Ubuntu VM | `ubuntu/ssh-baseline`, then `ubuntu/core-install` (cloud-init already set the user, key and address) | `ansible/inventories/host_vars/` |
| Athena | `ubuntu/setup-athena`, `ubuntu/cluster-access` | [index.md](index.md) |
| The other single-purpose VMs | `ubuntu/setup-edge`, `setup-auth`, `setup-monitor`, `setup-runner`, `setup-unifi`, `setup-torrent`, `setup-potato-bind9` | each VM's `host_vars` and its app folder |
| Proxmox hosts (`ansible/playbooks/proxmox/`) | `repos` (updates), `network-setup` (a fresh host's bridges), `node-exporter`, `thermal`, `tailscale`, `certificates`, `sso`, `no-nag`, `notifications`, `vm-startup-order` | [2-proxmox](../2-proxmox/index.md) |
| PBS | `backup/pbs-certificate`, `pbs-sso`, `pbs-restore-drill`, and the Proxmox ones that list `backup_servers` | [PBS](../4-storage/PBS/README.md) |
| Backups and their checks | `backup/host-backups`, `docker/db-dumps`, `backup/restore-canary`, `backup/repo-mirror-check` | [Backup-Recovery.md](../Backup-Recovery.md) |
| Docker hosts | `docker/daemon-config`, `nfs-mounts`, `published-ports-firewall`, `repo-sync`, `image-prune` | [6-docker](../6-docker/index.md) |
| Security baselines and audits | `ubuntu/ssh-baseline`, `lab-tls`, `audit-*`, `check-ssh-config`, `lynis-scan` | [5-security](../5-security/index.md) |
