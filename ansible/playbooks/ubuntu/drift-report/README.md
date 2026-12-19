---
tags: [area/ansible, type/readme]
---

# Drift report

Lists, per host, everything that was configured outside the OS packages: the things a rebuild would lose unless a playbook (or a note in the docs) recreates them. It only reads.

```bash
cd ~/homelab/ansible
ansible-playbook playbooks/ubuntu/drift-report/main.yaml -l dock-prod
```

The report is printed and saved to `/tmp/drift-report/<host>.txt` on the machine that ran Ansible.

## Sections

| Section | What it shows |
|---|---|
| cron | User crontabs, and files in `/etc/cron.*` that no package installed. |
| systemd | Unit files and drop-in overrides in `/etc/systemd` that no package installed, with enabled/active state; failed units. |
| /etc changed | Package config files that differ from the packaged version (for example `sshd_config`). |
| /etc added | Files in the usual configuration folders (sysctl, sudoers, apt sources, docker, netplan, sshd, udev, logrotate, samba, ...) that no package installed. |
| fstab | Mount lines outside a managed block. On the Docker hosts this should be empty: `playbooks/docker/nfs-mounts` owns them. |
| /etc/hosts | Lines beyond localhost. |
| packages | Packages installed by hand after the OS install. |
| software outside packages | `/usr/local/bin`, `/usr/local/sbin`, `/opt`. |
| users | Accounts that can log in, their groups, how many SSH keys each accepts. |
| docker | Containers not started from a compose folder in the repo; host folders bound into containers outside the repo and `/mnt` (the data folders a rebuild has to recreate). |
| state | Reboot required, pending updates, disk and swap use. |

## What to do with a line

Every line is one of three things:

1. **Owned by a playbook already** (node_exporter's unit, the host-backups timer, the nfs-mounts block). Nothing to do. If it is noisy, it can be added to an "expected" list later.
2. **Needed, but made by hand.** Put it in a playbook, or in the service's README when it can't be automated (a credentials file).
3. **Not needed.** Remove it from the host.

The goal is not an empty report. It is that every line has an owner in git.

## Not covered

Data inside applications (Semaphore templates, Gitea settings, TrueNAS shares, UniFi) and anything under `/home` except container bind folders.
