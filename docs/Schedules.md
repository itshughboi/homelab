# Schedules: everything that runs on a timer

Written by `scripts/schedules.sh --write` on 2026-12-11. Do not edit by hand: run the script again. "Last run" and "Next run" are as of that moment. Where a new job goes and how a missed run is noticed: [ansible/semaphore/README.md](../ansible/semaphore/README.md), section Schedules.

| Where | Job | Schedule | Last run | Next run | What |
|---|---|---|---|---|---|
| Gitea Actions | `ci.yaml` | `23 10 * * 0` (UTC) | - | - | Sunday 03:23 America/Denver (MST 04:23 is fine too) |
| Gitea Actions | `public-mirror.yaml` | `17 12 * * 0` (UTC) | - | - | Sundays 12:17 UTC (05:17 in Denver in winter, 06:17 in summer) |
| Gitea Actions | `renovate.yaml` | `17 9,21 * * *` (UTC) | - | - | UTC = 03:17 and 15:17 America/Denver (MDT) |
| Gitea Actions | `scheduled.yaml` | `0 11 * * 0` (UTC) | - | - | weekly: Sunday |
| Gitea Actions | `scheduled.yaml` | `0 12 1 * *` (UTC) | - | - | monthly: the 1st |
| Gitea Actions | `scheduled.yaml` | `0 17 15 1,4,7,10 *` (UTC) | - | - | quarterly: secret rotation |
| Gitea Actions -> Semaphore | docker-image-prune | weekly | - | - | Weekly (scheduled.yaml): remove unused Docker images on dock-prod. The CI runner VM has its own cleanup timer (ci-cleanup). |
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
| Gitea Actions -> Semaphore | proxmox-pbs-storage | quarterly | - | - | Each Proxmox installation's own backup-only PBS login and its storage "pbs" (a new token only where needed, or rotate=true). Quarterly with rotate=true (scheduled.yaml): secret rotation. |
| Gitea Actions -> Semaphore | proxmox-sso | quarterly | - | - | Pocket ID login on both Proxmox installations: OIDC client, realm (new secret only when needed, on both), users and roles. API key from SOPS. Quarterly with rotate=true (scheduled.yaml): secret rotation. |
| Gitea Actions -> Semaphore | pbs-sso | quarterly | - | - | Pocket ID login on PBS: OIDC client, realm Pocket (new secret only when it is missing, or rotate=true), the admin user. API key from SOPS. Quarterly with rotate=true (scheduled.yaml): secret rotation. |
| dock-prod | disk-usage-report (systemd timer) | `OnCalendar=hourly` | Sat 2026-12-12 00:01:24 UTC | Sat 2026-12-12 01:04:33 UTC | Log what is using disk space (for Loki) |
| dock-prod | dock-prod-dumps (systemd timer) | `OnCalendar=*-*-* 23:30:00 America/Denver` | Fri 2026-12-11 06:30:16 UTC | Sat 2026-12-12 06:30:00 UTC | Consistent database dumps and volume archives (before restic) |
| dock-prod | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Sat 2026-12-12 00:53:23 UTC | - | Fast-forward ~/homelab to Gitea main |
| dock-prod | nfs-mount-check (systemd timer) | `OnBootSec=2min OnUnitActiveSec=1min` | Sat 2026-12-12 00:55:53 UTC | - | Check the NFS mounts for the node exporter (ansible/playbooks/docker/nfs-mounts) |
| dock-prod | pocket-id-snapshot (systemd timer) | `OnCalendar=*:0/15` | Sat 2026-12-12 00:45:24 UTC | Sat 2026-12-12 01:00:39 UTC | Snapshot Pocket ID's database and ship it to Athena |
| dock-prod | vaultwarden-backup (systemd timer) | `OnCalendar=*-*-* 08:00:00 America/Denver` | Fri 2026-12-11 15:04:16 UTC | Sat 2026-12-12 15:02:08 UTC | Vaultwarden backup (encrypted, test-restored) |
| athena | athena-dumps (systemd timer) | `OnCalendar=*-*-* 23:15:00 America/Denver` | Fri 2026-12-11 06:15:01 UTC | Sat 2026-12-12 06:15:00 UTC | athena-dumps (encrypted, pushed to dock-prod) |
| athena | config-drift (systemd timer) | `OnCalendar=hourly` | Sat 2026-12-12 00:05:01 UTC | Sat 2026-12-12 01:03:20 UTC | Live configuration vs git (UniFi firewall, Tailscale) -> Prometheus metrics |
| athena | homelab-repo-sync (systemd timer) | `OnBootSec=5min OnUnitActiveSec=15min` | Sat 2026-12-12 00:50:03 UTC | - | Fast-forward ~/homelab to Gitea main |
| athena | merge-watch (systemd timer) | `OnBootSec=2min OnUnitInactiveSec=1min` | Sat 2026-12-12 00:55:35 UTC | - | Deploy and apply what was merged to main, once CI passed (plan only) |
| athena | pocket-id-snapshot-check (systemd timer) | `OnCalendar=*-*-* 06:30:00` | Fri 2026-12-11 06:30:03 UTC | Sat 2026-12-12 06:30:00 UTC | Prune and test-restore Pocket ID snapshots |
| athena | repo-mirror-check (systemd timer) | `OnBootSec=15min OnUnitActiveSec=6h` | Sat 2026-12-12 00:52:03 UTC | - | Is the private GitHub copy of the homelab repo current and private? |
| runner | docker-ci-cleanup (systemd timer) | `OnCalendar=Sun 05:00` | Sun 2026-12-06 05:28:27 UTC | Sun 2026-12-13 05:00:33 UTC | Remove unused Docker images, volumes and build cache (CI leftovers) |
| pve-srv-1 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-11 17:00:06 MST | Fri 2026-12-11 18:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-1 | pbs-restore-drill (systemd timer) | `OnCalendar=Wed *-*-* 12:00:00 America/Denver` | Wed 2026-12-09 12:00:06 MST | Wed 2026-12-16 12:00:00 MST | PBS restore drill: restore, boot and delete one VM backup |
| pve-srv-1 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-11 00:45:00 MST | Sat 2026-12-12 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-1 | backup-3ac2f4e0-0b5b (Proxmox job) | `sun 05:30` | - | - | storage pbs; vmid 1000;  |
| pve-srv-1 | daily-docker-hosts (Proxmox job) | `04:30` | - | - | storage pbs; vmid 108,110,112,113;  |
| pve-srv-2 | pbs-freshness (systemd timer) | `OnCalendar=hourly` | Fri 2026-12-11 17:00:08 MST | Fri 2026-12-11 18:00:00 MST | PBS snapshot freshness -> Prometheus metrics |
| pve-srv-2 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-11 00:45:08 MST | Sat 2026-12-12 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-2 | talos-nodes (Proxmox job) | `05:30` | - | - | storage pbs; vmid 901,902,903,904,905,906;  |
| pve-srv-3 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-11 00:45:13 MST | Sat 2026-12-12 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pve-srv-4 | pve-config-backup (systemd timer) | `OnCalendar=*-*-* 00:45:00 America/Denver` | Fri 2026-12-11 00:45:22 MST | Sat 2026-12-12 00:45:00 MST | pve-config-backup (encrypted, pushed to dock-prod) |
| pbs | prune-job keep-top (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | prune-job keep-talos (PBS) | `08:30` | - | - | datastore zfs-backups |
| pbs | verify-job verify-zfs-backups (PBS) | `07:00` | - | - | datastore zfs-backups |
| pbs | garbage collection: zfs-backups (PBS) | `09:00` | - | - | frees the space of pruned backups |
| Talos cluster | kube-system/descheduler (CronJob) | `*/15 * * * *` (UTC) | 2026-12-12T00:45:06Z | - |  |
| Talos cluster | kube-system/etcd-backup (CronJob) | `30 8 * * *` (UTC) | 2026-12-11T08:30:28Z | - |  |
| Talos cluster | kube-system/hubble-generate-certs (CronJob) | `0 0 1 */4 *` (UTC) | - | - |  |
| Talos cluster | longhorn-system/backup-daily (CronJob) | `0 9 * * *` (UTC) | 2026-12-11T09:02:54Z | - |  |
| Talos cluster | longhorn-system/trim-weekly (CronJob) | `0 10 * * 0` (UTC) | 2026-12-06T10:01:43Z | - |  |
| Talos cluster | romm/romm-db-backup (CronJob) | `15 9 * * *` (UTC) | 2026-12-11T09:15:05Z | - |  |

Not read by the script: TrueNAS tasks (snapshots, scrubs, replication), UniFi's speed test, Renovate's schedule (`renovate.json`).
