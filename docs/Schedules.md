# Schedules: everything that runs on a timer

Written by `scripts/schedules.sh --write` on 2026-11-30. Do not edit by hand: run the script again. "Last run" and "Next run" are as of that moment. Where a new job goes and how a missed run is noticed: [ansible/semaphore/README.md](../ansible/semaphore/README.md), section Schedules.

| Where | Job | Schedule | Last run | Next run | What |
|---|---|---|---|---|---|
| Gitea Actions | `ci.yaml` | `23 10 * * 0` (UTC) | - | - | Sunday 03:23 America/Denver (MST 04:23 is fine too) |
| Gitea Actions | `renovate.yaml` | `17 9,21 * * *` (UTC) | - | - | UTC = 03:17 and 15:17 America/Denver (MDT) |
| Gitea Actions | `scheduled.yaml` | `0 11 * * 0` (UTC) | - | - | weekly: Sunday |
| Gitea Actions | `scheduled.yaml` | `0 12 1 * *` (UTC) | - | - | monthly: the 1st |
| Gitea Actions -> Semaphore | docker-image-prune | weekly | - | - | Weekly (scheduled.yaml): remove unused Docker images on dock-prod. Athena has its own cleanup timer (ci-cleanup). |
| Gitea Actions -> Semaphore | disk-health | weekly | - | - | Weekly (scheduled.yaml): SMART health of the physical disks; ntfy if one is failing. Limited to the Proxmox hosts: a VM has no real disks to read. |
| Gitea Actions -> Semaphore | ssh-baseline | weekly | - | - | Weekly (scheduled.yaml): re-applies the SSH settings (keys only) on every Linux host, so a host that drifted is put back. |
| Gitea Actions -> Semaphore | snapshot-prune | weekly | - | - | Weekly (scheduled.yaml): deletes old pre-maintenance VM snapshots (ansible-*) on the Proxmox hosts. |
| Gitea Actions -> Semaphore | check-ssh-config | monthly | - | - | Monthly (scheduled.yaml): SSH configuration audit across all hosts. |
| Gitea Actions -> Semaphore | audit-users | monthly | - | - | Monthly (scheduled.yaml): user and privilege audit across all hosts. |
| Gitea Actions -> Semaphore | audit-listening-ports | monthly | - | - | Monthly (scheduled.yaml): every port listening beyond localhost, across all hosts. |
| Gitea Actions -> Semaphore | host-inventory | monthly | - | - | Monthly (scheduled.yaml): snapshot of every host (OS, kernel, CPU, RAM, disks, addresses). Read-only. |
| Gitea Actions -> Semaphore | vm-inventory | monthly | - | - | Monthly (scheduled.yaml): every VM on the Proxmox hosts with its size and state. Read-only. |
| Gitea Actions -> Semaphore | lynis-scan | monthly | - | - | Monthly (scheduled.yaml): Lynis hardening audit with a score per host. Read-only. |
| Gitea Actions -> Semaphore | postgres-maintenance | monthly | - | - | Monthly (scheduled.yaml): VACUUM ANALYZE in every Postgres container on the Docker hosts. |
| dock-prod | disk-usage-report (systemd timer) | `OnCalendar=hourly` | - | Mon 2026-11-30 21:00:58 UTC | Log what is using disk space (for Loki) |
| dock-prod | dock-prod-dumps (systemd timer) | `OnCalendar=*-*-* 23:30:00 America/Denver` | Mon 2026-11-30 06:30:04 UTC | Tue 2026-12-01 06:30:00 UTC | Consistent database dumps and volume archives (before restic) |
| dock-prod | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Mon 2026-11-30 20:15:13 UTC | - | Fast-forward ~/homelab to Gitea main |
| dock-prod | pocket-id-snapshot (systemd timer) | `OnCalendar=*:0/15` | Mon 2026-11-30 20:15:32 UTC | Mon 2026-11-30 20:30:34 UTC | Snapshot Pocket ID's database and ship it to Athena |
| dock-prod | vaultwarden-backup (systemd timer) | `OnCalendar=*-*-* 08:00:00 America/Denver` | Mon 2026-11-30 15:04:04 UTC | Tue 2026-12-01 15:00:14 UTC | Vaultwarden backup (encrypted, test-restored) |
| athena | athena-dumps (systemd timer) | `OnCalendar=*-*-* 23:15:00 America/Denver` | Mon 2026-11-30 06:15:03 UTC | Tue 2026-12-01 06:15:00 UTC | athena-dumps (encrypted, pushed to dock-prod) |
| athena | config-drift (systemd timer) | `OnCalendar=hourly` | Mon 2026-11-30 20:05:00 UTC | Mon 2026-11-30 21:00:00 UTC | Live configuration vs git (UniFi firewall, Tailscale) -> Prometheus metrics |
| athena | docker-ci-cleanup (systemd timer) | `OnCalendar=Sun 05:00` | Sun 2026-11-29 05:07:43 UTC | Sun 2026-12-06 05:21:38 UTC | Remove unused Docker images, volumes and build cache (CI leftovers) |
| athena | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Mon 2026-11-30 20:21:56 UTC | - | Fast-forward ~/homelab to Gitea main |
| athena | pocket-id-snapshot-check (systemd timer) | `OnCalendar=*-*-* 06:30:00` | Mon 2026-11-30 06:30:03 UTC | Tue 2026-12-01 06:30:00 UTC | Prune and test-restore Pocket ID snapshots |
| pve-srv-1 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Mon 2026-11-30 13:00:06 MST | Mon 2026-11-30 14:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-1 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Mon 2026-11-30 00:45:06 MST | Tue 2026-12-01 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-1 | backup-3ac2f4e0-0b5b (Proxmox job) | `sun 05:30` | - | - | storage pbs; vmid 1000;  |
| pve-srv-1 | backup-41605da9-bb21 (Proxmox job) (disabled) | `sun 06:00` | - | - | storage synology-pbs; vmid 110;  |
| pve-srv-1 | daily-docker-hosts (Proxmox job) | `04:30` | - | - | storage pbs; vmid 108,110;  |
| pve-srv-2 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Mon 2026-11-30 13:00:08 MST | Mon 2026-11-30 14:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-2 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Mon 2026-11-30 00:45:08 MST | Tue 2026-12-01 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-2 | talos-nodes (Proxmox job) | `05:30` | - | - | storage pbs; vmid 901,902,903,904,905,906;  |
| pve-srv-3 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Mon 2026-11-30 00:45:14 MST | Tue 2026-12-01 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-3 | talos-nodes (Proxmox job) | `05:30` | - | - | storage pbs; vmid 901,902,903,904,905,906;  |
| pve-srv-4 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Mon 2026-11-30 00:45:18 MST | Tue 2026-12-01 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-4 | talos-nodes (Proxmox job) | `05:30` | - | - | storage pbs; vmid 901,902,903,904,905,906;  |
| pbs | prune-job keep-talos (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | prune-job keep-top (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | prune-job default-synology-75d5379b-bacf-4 (PBS) | `21:30` | - | - | datastore synology |
| pbs | verify-job v-e1d82cac-2050 (PBS) | `daily` | - | - | datastore synology |
| pbs | verify-job verify-zfs-backups (PBS) | `07:00` | - | - | datastore zfs-backups |
| pbs | garbage collection: synology (PBS) | `08:45` | - | - | frees the space of pruned backups |
| pbs | garbage collection: zfs-backups (PBS) | `09:00` | - | - | frees the space of pruned backups |
| Talos cluster | kube-system/descheduler (CronJob) | `*/15 * * * *` (UTC) | 2026-11-30T20:15:05Z | - |  |
| Talos cluster | kube-system/etcd-backup (CronJob) (suspended) | `30 8 * * *` (UTC) | 2026-11-27T08:30:10Z | - |  |
| Talos cluster | kube-system/hubble-generate-certs (CronJob) | `0 0 1 */4 *` (UTC) | - | - |  |
| Talos cluster | longhorn-system/trim-weekly (CronJob) | `0 10 * * 0` (UTC) | 2026-11-29T10:01:54Z | - |  |

Not read by the script: TrueNAS tasks (snapshots, scrubs, replication), UniFi's speed test, Renovate's schedule (`renovate.json`).
