---
tags: [area/ansible, type/reference]
---

# Schedules: everything that runs on a timer

Written by `scripts/schedules.sh --write` on 2026-12-18. Do not edit by hand: run the script again. "Last run" and "Next run" are as of that moment. Where a new job goes and how a missed run is noticed: [ansible/semaphore/README.md](../ansible/semaphore/README.md), section Schedules.

| Where | Job | Schedule | Last run | Next run | What |
|---|---|---|---|---|---|
| Gitea Actions | `ci.yaml` | `23 10 * * 0` (UTC) | - | - | Sunday 03:23 America/Denver (MST 04:23 is fine too) |
| Gitea Actions | `public-mirror.yaml` | `17 12 * * 0` (UTC) | - | - | Sundays 12:17 UTC (05:17 in Denver in winter, 06:17 in summer) |
| Gitea Actions | `renovate.yaml` | `17 9,21 * * *` (UTC) | - | - | UTC = 03:17 and 15:17 America/Denver (MDT) |
| Gitea Actions | `scheduled.yaml` | `0 12 1 * *` (UTC) | - | - | monthly: the 1st, README staleness report |
| Athena -> Semaphore | docker-image-prune | weekly | - | - | Weekly (scheduled-jobs.tsv): remove unused Docker images and build cache older than a week on dock-prod and Athena. The CI runner VM has its own cleanup timer (ci-cleanup). |
| Athena -> Semaphore | vscode-server-cleanup | weekly | - | - | Weekly (scheduled-jobs.tsv): on every Ubuntu host, keep the two newest VS Code Remote servers in ~/.vscode-server and remove the older ones (and its cached extension installers). |
| Athena -> Semaphore | ci-image | weekly | - | - | Build the Ansible Lint job's CI image (.gitea/images/ansible) on Athena from main and push it to Gitea's registry (:commit and :latest). Started by apply-on-merge and weekly. |
| Athena -> Semaphore | disk-health | weekly | - | - | Weekly (scheduled-jobs.tsv): SMART health of the physical disks; ntfy if one is failing. Limited to the Proxmox hosts: a VM has no real disks to read. |
| Athena -> Semaphore | ssh-baseline | weekly | - | - | Weekly (scheduled-jobs.tsv): re-applies the SSH settings (keys only) on every Linux host, so a host that drifted is put back. |
| Athena -> Semaphore | snapshot-prune | weekly | - | - | Weekly (scheduled-jobs.tsv): deletes old pre-maintenance VM snapshots (ansible-*) on the Proxmox hosts. |
| Athena -> Semaphore | check-ssh-config | monthly | - | - | Monthly (scheduled-jobs.tsv): SSH configuration audit across all hosts. |
| Athena -> Semaphore | audit-users | monthly | - | - | Monthly (scheduled-jobs.tsv): user and privilege audit across all hosts. |
| Athena -> Semaphore | audit-listening-ports | monthly | - | - | Monthly (scheduled-jobs.tsv): every port listening beyond localhost, across all hosts. |
| Athena -> Semaphore | lab-tls | monthly | - | - | Lab CA certificates on every host that talks mutual TLS (Loki first): makes missing keys on the hosts, signs or renews certificates with under 60 days left, restarts their readers. Monthly from scheduled-jobs. |
| Athena -> Semaphore | host-inventory | monthly | - | - | Monthly (scheduled-jobs.tsv): snapshot of every host (OS, kernel, CPU, RAM, disks, addresses). Read-only. |
| Athena -> Semaphore | vm-inventory | monthly | - | - | Monthly (scheduled-jobs.tsv): every VM on the Proxmox hosts with its size and state. Read-only. |
| Athena -> Semaphore | lynis-scan | monthly | - | - | Monthly (scheduled-jobs.tsv): Lynis hardening audit with a score per host. Read-only. |
| Athena -> Semaphore | postgres-maintenance | monthly | - | - | Monthly (scheduled-jobs.tsv): VACUUM ANALYZE in every Postgres container on the Docker hosts. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | ubuntu-update | monthly | - | - | DISRUPTIVE: apt dist-upgrade on the Ubuntu VMs named in the run's limit, one at a time, reboot when needed. Fails without a limit. Never Proxmox or PBS; Athena is upgraded but not rebooted from here. |
| Athena -> Semaphore | proxmox-pbs-storage | quarterly | - | - | Each Proxmox installation's own backup-only PBS login and its storage "pbs" (a new token only where needed, or rotate=true). Quarterly with rotate=true (scheduled-jobs.tsv): secret rotation. |
| Athena -> Semaphore | proxmox-sso | quarterly | - | - | Pocket ID login on both Proxmox installations: OIDC client, realm (new secret only when needed, on both), users and roles. API key from SOPS. Quarterly with rotate=true (scheduled-jobs.tsv): secret rotation. |
| Athena -> Semaphore | pbs-sso | quarterly | - | - | Pocket ID login on PBS: OIDC client, realm Pocket (new secret only when it is missing, or rotate=true), the admin user. API key from SOPS. Quarterly with rotate=true (scheduled-jobs.tsv): secret rotation. |
| dock-prod | disk-usage-report (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-18 19:02:00 UTC | Fri 2026-12-18 20:03:35 UTC | Log what is using disk space (for Loki) |
| dock-prod | dock-prod-dumps (systemd timer) | `OnCalendar=*-*-* 23:30:00 America/Denver` | Fri 2026-12-18 06:30:01 UTC | Sat 2026-12-19 06:30:00 UTC | Consistent database dumps and volume archives (before restic) |
| dock-prod | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Fri 2026-12-18 19:50:00 UTC | - | Fast-forward ~/homelab to Gitea main |
| dock-prod | nfs-mount-check (systemd timer) | `OnBootSec=2min OnUnitActiveSec=1min` | Fri 2026-12-18 19:51:32 UTC | - | Check the NFS mounts for the node exporter (ansible/playbooks/docker/nfs-mounts) |
| dock-prod | pocket-id-snapshot (systemd timer) (disabled) | `OnCalendar=*:0/15` | - | - | Snapshot Pocket ID's database and ship it to Athena |
| dock-prod | restore-canary (systemd timer) | `OnCalendar=Sun *-*-* 14:30:00 America/Denver` | - | Sun 2026-12-20 21:30:00 UTC | Restore canary: read the newest dumps back from restic and load them |
| dock-prod | vaultwarden-backup (systemd timer) (disabled) | `OnCalendar=*-*-* 08:00:00 America/Denver` | - | - | Vaultwarden backup (encrypted, test-restored) |
| athena | ansible-drift (systemd timer) | `OnCalendar=*-*-* 02:30:00 America/Denver` | - | Sat 2026-12-19 09:34:06 UTC | Hosts vs their playbooks (Ansible --check through Semaphore) -> Prometheus metrics |
| athena | athena-dumps (systemd timer) | `OnCalendar=*-*-* 23:15:00 America/Denver` | Fri 2026-12-18 06:15:00 UTC | Sat 2026-12-19 06:15:00 UTC | athena-dumps (encrypted, pushed to dock-prod) |
| athena | config-drift (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-18 19:00:57 UTC | Fri 2026-12-18 20:03:35 UTC | Live configuration vs git (UniFi firewall, Tailscale) -> Prometheus metrics |
| athena | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Fri 2026-12-18 19:41:53 UTC | - | Fast-forward ~/homelab to Gitea main |
| athena | merge-watch (systemd timer) | `OnBootSec=2min OnUnitInactiveSec=1min` | Fri 2026-12-18 19:51:03 UTC | - | Deploy and apply what was merged to main, once CI passed (live) |
| athena | pocket-id-snapshot-check (systemd timer) | `OnCalendar=*-*-* 06:30:00` | Fri 2026-12-18 06:30:00 UTC | Sat 2026-12-19 06:30:00 UTC | Prune and test-restore Pocket ID snapshots |
| athena | repo-mirror-check (systemd timer) | `OnBootSec=15min OnUnitActiveSec=6h` | Fri 2026-12-18 15:01:08 UTC | - | Is the private GitHub copy of the homelab repo current and private? |
| athena | scheduled-jobs-monthly (systemd timer) | `OnCalendar=*-*-01 05:00:00 America/Denver` | - | Fri 2027-01-01 12:00:00 UTC | scheduled-jobs-monthly.service |
| athena | scheduled-jobs-quarterly (systemd timer) | `OnCalendar=*-01,04,07,10-15 10:00:00 America/Denver` | - | Fri 2027-01-15 17:00:00 UTC | scheduled-jobs-quarterly.service |
| athena | scheduled-jobs-weekly (systemd timer) | `OnCalendar=Sun *-*-* 04:00:00 America/Denver` | Sun 2026-12-13 11:00:00 UTC | Sun 2026-12-20 11:00:00 UTC | scheduled-jobs-weekly.service |
| athena | vaultwarden-offsite-check (systemd timer) | `OnCalendar=*-*-* 09:30:00 America/Denver` | Fri 2026-12-18 16:30:03 UTC | Sat 2026-12-19 16:30:00 UTC | Check Vaultwarden's off-VM archives |
| runner | docker-ci-cleanup (systemd timer) | `OnCalendar=Sun 05:00` | Sun 2026-12-13 05:00:39 UTC | Sun 2026-12-20 05:19:46 UTC | Remove unused Docker images, volumes and build cache (CI leftovers) |
| pve-srv-1 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-18 12:00:04 MST | Fri 2026-12-18 13:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-1 | pbs-restore-drill (systemd timer) | `OnCalendar=Wed *-*-* 12:00:00 America/Denver` | Wed 2026-12-16 12:00:06 MST | Wed 2026-12-23 12:00:00 MST | PBS restore drill: restore, boot and delete one VM backup |
| pve-srv-1 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-18 00:45:06 MST | Sat 2026-12-19 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-1 | backup-3ac2f4e0-0b5b (Proxmox job) | `sun 05:30` | - | - | storage pbs; vmid 1000;  |
| pve-srv-1 | daily-docker-hosts (Proxmox job) | `04:30` | - | - | storage pbs; vmid 108,110,111,112,113,114,116,910;  |
| pve-srv-2 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-18 12:00:02 MST | Fri 2026-12-18 13:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-2 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-18 00:45:01 MST | Sat 2026-12-19 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-2 | talos-nodes (Proxmox job) | `05:30` | - | - | storage pbs; vmid 901,902,903,904,905,906;  |
| pve-srv-3 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-18 00:45:14 MST | Sat 2026-12-19 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-4 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-18 00:45:23 MST | Sat 2026-12-19 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pbs | prune-job keep-talos (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | prune-job keep-top (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | verify-job verify-zfs-backups (PBS) | `07:00` | - | - | datastore zfs-backups |
| pbs | garbage collection: zfs-backups (PBS) | `09:00` | - | - | frees the space of pruned backups |
| Talos cluster | kube-system/descheduler (CronJob) | `*/15 * * * *` (UTC) | 2026-12-18T19:45:08Z | - |  |
| Talos cluster | kube-system/etcd-backup (CronJob) | `30 8 * * *` (UTC) | 2026-12-18T08:30:23Z | - |  |
| Talos cluster | kube-system/hubble-generate-certs (CronJob) | `0 0 1 */4 *` (UTC) | - | - |  |
| Talos cluster | longhorn-system/backup-daily (CronJob) | `0 9 * * *` (UTC) | 2026-12-18T09:03:30Z | - |  |
| Talos cluster | longhorn-system/trim-weekly (CronJob) | `0 10 * * 0` (UTC) | 2026-12-13T10:01:24Z | - |  |
| Talos cluster | romm/romm-db-backup (CronJob) | `15 9 * * *` (UTC) | 2026-12-18T09:15:25Z | - |  |

Not read by the script: TrueNAS tasks (snapshots, scrubs, replication), UniFi's speed test, Renovate's schedule (`renovate.json`).
