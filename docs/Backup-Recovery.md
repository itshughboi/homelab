---
tags: [area/storage, type/reference]
reviewed: 2026-12-18
---

# Backup and recovery

> A backup you've never restored from is not a backup, it's a hope.

This page lists **only the backups that actually run today**, how to check each one, and how to
restore from it. The rebuild order is [BUILD.md](BUILD.md); what breaks when something dies is
[Dependency-Map.md](Dependency-Map.md).

## What protects what

Audited end to end on 2026-10-25. **Every job below reports through `backup-report`**: a failure
sends an urgent ntfy to that app's topic straight away, and the central Prometheus raises a
critical alert (repeated every 6 h until fixed) if it fails, goes stale or stops reporting
([Notifications.md](Notifications.md#backups-one-standard)).

| What | How | Where the copy goes | When | Checked | Alert topic |
|---|---|---|---|---|---|
| Athena (108), dock-prod (110), runner (111), monitor (112), unifi (113), edge (114), auth (116), torrent (910) VM images (every VM on pve-srv-1 but TrueNAS, PBS and the weekly tailscale-gateway, since 2026-12-17) | **PBS** `daily-docker-hosts` | `zfs-backups` on pve-srv-1 | daily 04:30 | PBS verify; `pbs-freshness` hourly (newest snapshot ≤ 26 h) | pbs (+ Proxmox's own → proxmox) |
| Talos nodes (901-906), whole VMs including the Longhorn disks | **PBS** `talos-nodes` (mini-PC cluster, added 2026-11-30) | `zfs-backups`, namespace `talos` | daily 05:30 | PBS verify; `pbs-freshness` hourly on pve-srv-2 (newest snapshot ≤ 26 h) | pbs |
| tailscale-gateway (1000) | **PBS** weekly job | `zfs-backups` | Sun 05:30 | `pbs-freshness` (≤ 8 days) | pbs |
| dock-prod `/home/hughboi` (bind mounts **and** everything below that lands in `backups/`; minus media and caches, see `apps/docker/restic/excludes.txt`) | **restic** (`apps/docker/restic`) | TrueNAS NFS `The Archive/Restic` | every 12 h; check 10 %/day | restic check | restic |
| Vaultwarden | `vaultwarden-backup.timer` (`ansible/playbooks/vaultwarden/backup.yaml`) | dock-prod `data/vaultwarden/backups` → restic | daily 08:00 | **test-restore every run** | vaultwarden |
| Pocket ID | `pocket-id-snapshot` (15 min, age-encrypted) + daily check (`docker/pocket-id-backup`) | Athena `backups/pocket-id` (+ Athena PBS) | 15 min | **test-restore every run** | pocket-id |
| Postgres: both Immich databases (Paperless, Grimmory and ezBookkeeping moved to Talos on 2026-12-14, where Longhorn backs up their volumes) | `dock-prod-dumps.timer` (`docker/db-dumps`): real dumps, not live files | `backups/dumps/<date>` → restic, 7 days | daily 23:30 | each dump read back (`pg_restore --list`, "Dump completed", archive listed) | the app's name |
| Paperless documents | same job: `document_exporter` + data/media volumes | same | daily 23:30 | manifest present | paperless |
| Named volumes (outside restic): mealie, hoarder | same job: tar of the volume | same | daily 23:30 | archive listed | the app's name |
| Every other SQLite db under `/home/hughboi/data` (grafana, jellyfin, n8n, freshrss, syncthing, …) | same job: SQLite online backup | same | daily 23:30 | `quick_check` | backups |
| Athena: Gitea (DB + repos/config), Semaphore DB, OpenTofu state DB (`tofu-state`), BIND zones | `athena-dumps.timer` (`backup/host-backups`), **age-encrypted**, pushed write-only to dock-prod | dock-prod `backups/athena` → restic | daily 23:15 | dumps read back | gitea, semaphore, tofu-state, bind9 |
| Proxmox host config (`/etc/pve`, network, ssh, apt, …) on every Proxmox host (pve-srv-1 to 4, all four in `BackupNeverReported`) | `pve-config-backup.timer` (`backup/host-backups`): to **PBS, encrypted on the host** (key per installation in `host-backups/pbs-keys.sops.yaml`, through its backup-only PBS login), plus an **age-encrypted** tarball kept 14 days on the host; pve-srv-1's also pushed write-only to pve-srv-2 (PBS runs on pve-srv-1) | PBS `host/pve-srv-N` (pve-srv-1 at the top level, the mini PCs in namespace `talos`); pve-srv-2 `/var/backups/peers/pve-srv-1` | daily 00:45 | size check | proxmox |
| Immich (both) | Immich's own nightly DB dump, and since 2026-12-01 a checked `pg_dump` of each instance in `dock-prod-dumps` | `immich/upload/backups` and `backups/dumps` → restic; immich-2 on TrueNAS | daily | the dump is listed with `pg_restore` | `immich-home`, `immich-2` on backup-report |
| UniFi | the controller's own automatic backups (`.unf`), inside the `unifi` VM | the VM's daily PBS backup (row above) | daily | PBS verify; `pbs-freshness` | pbs |
| Restore drill: a whole VM from PBS | `pbs-restore-drill.timer` on pve-srv-1 (`backup/pbs-restore-drill`): the newest backup of Athena restored to scratch VM 9900, booted with its network unplugged, guest agent checked, deleted | – | weekly, Wed 12:00 | **restore + boot every run** | pbs |
| Restore canary: the restic repository and the database dumps | `restore-canary.timer` on dock-prod (`backup/restore-canary`): restores the newest dumps folder from the newest restic snapshot with `--verify`, compares it with the copies on disk, loads each Postgres dump into a throwaway container of the live database's image (no network) and integrity-checks each SQLite copy | – (restored to the share's `tmp-for-restore/canary`, removed after) | weekly, Sun 14:30 | **restore + load every run** | restic |
| Talos: the cluster's own backups (paused 2026-11-30 to 2026-12-08: the nodes had no path to the storage network) | Longhorn `backup-daily` (`apps/kubernetes/talos/platform/longhorn/recurring-jobs.yaml`) + etcd CronJob (`platform/etcd-backup/`, snapshots **age-encrypted** to the homelab and Mac keys), over each node's VLAN 40 card | TrueNAS `The Archive/talos` (NFS `10.10.40.5`) | nightly | Longhorn drill 10-20 | `BackupJobMissing` (no success in 26 h) and `BackupJobNeverSucceeded` (`platform/monitoring/homelab-rules.yaml`) |
| RomM's database (on Talos since 2026-12-09; library, saves and covers are files on TrueNAS `Gaming`) | `romm-db-backup` CronJob (`apps/kubernetes/talos/apps/romm/db-backup.yaml`): `mariadb-dump`, **age-encrypted** like the etcd snapshots | TrueNAS `Gaming/romm/db-backups`, 14 days | nightly 09:15 UTC | the dump must be non-empty | `BackupJobMissing`, `BackupJobNeverSucceeded` |
| The repo itself (history, the SOPS-encrypted secrets, network policy) | git | Gitea on Athena, the Mac's clone, and the private GitHub copy `itshughboi/homelab-mirror` (Gitea's push mirror, off-site) | every push | `repo-mirror-check` on Athena every 6 h: GitHub is at Gitea's commit and still private | `repo-mirror` (backups) |
| The age private keys | Vaultwarden + paper | – | – | – | – |

**Restore the encrypted ones:** `age -d -i <homelab or Mac age key> <file>.age > <file>`, then
`pg_restore` / `mysql` / `tar -xzf` as usual.

> [!CAUTION] Still no off-site copy, and the photos have no verified second copy
> Everything above ends on pve-srv-1 (PBS disks, TrueNAS disks). TrueNAS snapshots per dataset are in git since 2026-12-17 (`storage/truenas/snapshots.tsv`, `scripts/truenas-snapshots.sh`): photos daily, weekly and monthly for a year, the live apps hourly. They guard against deletion by mistake, not against losing the pool. Open work: the off-site copy below.

### Data retention: nothing is lost by accident

Decided 2026-10-25: retired apps' data and anything removed from a host must stay recoverable for
years, not vanish when a backup tool prunes old snapshots.

- **Permanent archive:** dock-prod `/home/hughboi/archive/` (`sunset/<app>/` for retired apps:
  their final data, compose file and a README saying what's in it and how to restore). **Nothing ever
  deletes from it**, restic copies it every run, and it goes off-site with the critical data. When an
  app is retired, its data goes here first (n8n: `archive/sunset/n8n/`). Later this can move to a
  `Sunset` dataset on TrueNAS.
- **restic keeps one snapshot per year forever** (plus recent dailies/weeklies/monthlies), so even
  something deleted by mistake is still in that year's snapshot: `--keep-last 14 --keep-daily 14
  --keep-weekly 8 --keep-monthly 24 --keep-yearly unlimited` (`RESTIC_FORGET_ARGS` in
  `apps/docker/restic/compose.yaml`; keep the two in sync).
- **What restic leaves out** (`apps/docker/restic/excludes.txt`, reasons in its README): media and
  things that rebuild themselves, never app data. `nugs_downloader/` (concerts and logs; the
  scripts are in Gitea `hughboi/nugs_downloader`), video/audio files directly in `~`,
  `.vscode-server/`, `.cache/`. Retired apps are moved into `archive/sunset/` instead of excluded
  (2026-10-25: uptime-kuma, soularr, crowdsec, vaultwarden-corrupted-2026-04-23).
- **PBS** keeps 7 daily, 8 weekly, 12 monthly, 1 yearly per VM of pve-srv-1, and 7 daily, 4 weekly per Talos node (`proxmox/pbs-jobs.json`).
- The local dump folders (`backups/dumps`, 7 days) are short on purpose: restic holds their history.

### Off-site (decided 2026-10-25, not built yet)

The **Synology** moves to a friend's house and receives backups **over Tailscale**. Only what can't
be re-acquired goes there: **photos yes, concerts and other downloadable media no.**

| Goes off-site | Doesn't |
|---|---|
| The restic repository (every app's data, database dumps, encrypted Athena/Proxmox dumps, the permanent archive) | Jellyfin media, concerts, YT audios |
| Photos: `The Archive/Epoch-1`, `Epoch-2` (Immich), `immich-2` (immich-2) | Romm games |
| `immich-2` (irreplaceable, confirmed); `Music`: undecided, depends on its size | PBS VM images (the restic copy + git rebuild the VMs) |

Same standard as every other backup: each sync reports through backup-report (stale after 26 h,
alerts repeat every 6 h).

**Not backed up by PBS, on purpose (decided 2026-10-25):** TrueNAS (105) and PBS (106). PBS backing
up its own VM would be a storage loop, and TrueNAS holds far too much data for the Synology; its
data will go off-site as a TrueNAS → Synology sync of the critical datasets instead (below). Export
each one's config from its web UI after changes.

### PBS VM backups

The jobs are in git: `proxmox/backup-jobs.json`, compared and applied with `scripts/pve-backup-jobs.sh` (after a rebuild: `--apply`). Each Proxmox installation logs in to PBS with a token of its own that can write backups but not delete them (the `proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`)); the mini-PC cluster writes into the namespace `talos`. How long backups are kept is therefore PBS's job: its prune jobs are in `proxmox/pbs-jobs.json`, applied with `scripts/pbs-jobs.sh` ("Keep" below), next to the daily verify job and the garbage-collection time. The Proxmox jobs themselves prune nothing.

| Job | Schedule | VMs | Target | Keep |
|---|---|---|---|---|
| `daily-docker-hosts` | daily 04:30 | 108 (Athena), 110 (dock-prod), 112 (monitor, with its data disk: Prometheus, Loki, Grafana, Alertmanager), 113 (unifi: the UniFi controller and its own automatic backups), 116 (auth: Pocket ID, oauth2-proxy and Vaultwarden, since 2026-12-16) | `pbs` | `keep-top`: 7 daily, 8 weekly, 12 monthly, 1 yearly |
| `backup-3ac2f4e0-0b5b` | weekly Sun 05:30 | 1000 (tailscale-gateway) | `pbs` | `keep-top` (same as above) |
| `talos-nodes` (mini-PC cluster) | daily 05:30 | 901-906 (Talos) | `pbs`, namespace `talos` | `keep-talos`: 7 daily, 4 weekly |

**Backup window: 04:30-09:00** (changed 2026-10-25 from 01:00): the owner is often up until ~4 am
and never between 4 and 9, and a PBS backup locks the VM (no config changes) and reads its whole
disk for about an hour. The small jobs (restic 00:00/12:00, database dumps 23:30, Athena dumps
23:15, Proxmox config 00:45, Vaultwarden 08:00) take seconds and don't lock anything, so they
stay where they are. Change a PBS schedule: edit the job in `proxmox/backup-jobs.json` on a branch (`scripts/pve-backup-jobs.sh` shows the difference), open a PR and merge: since 2026-12-01 the merge applies it (Semaphore template `proxmox-jobs`), and the run fails unless the live jobs then match. The same goes for `proxmox/pbs-jobs.json` (retention, verify, garbage collection). A change made in the UI is found by the hourly drift check (checks `pve-backup-jobs` and `pbs-jobs`, alert ConfigDrift after two hours); the next merge that touches the file puts it back, and `scripts/pve-backup-jobs.sh` (no arguments) shows it any time.

A Talos VM backup is a crash-consistent copy of each node, taken at slightly different moments: it brings the volumes' data back, but a restored control plane can need the etcd recovery steps of the runbook (chapter 13). It is a second, independent copy next to the cluster's own backups to TrueNAS.

All of them report through Proxmox's notification system (ntfy `/proxmox`, errors also to Discord:
[Notifications.md](Notifications.md)). Until 2026-10-25 every one of those ntfy posts failed
(HTTP 400: vzdump reports are over ntfy's 4 KB message limit; attachments are now on). Separately,
`pbs-freshness` on pve-srv-1 and on pve-srv-2 (for the mini-PC cluster) alerts if a VM's newest snapshot gets too old. Retention, prune, GC and
verify jobs are set on the PBS datastore: [4-storage/PBS §6](4-storage/PBS/README.md#6-backup-schedule--jobs).

**Consistency:** with the QEMU guest agent running, PBS freezes the VM's filesystems for the
snapshot (clean). Without it the backup is *crash-consistent* (like pulling the plug: databases
usually recover, not guaranteed).

- **Athena:** agent working since 2026-10-22 (`qm guest cmd 108 ping` returns nothing = OK).
  Athena's cloud-init used to regenerate its SSH host keys on such restarts; `ssh_deletekeys: false`
  in setup-athena prevents that now.
- **dock-prod:** agent working; the backup log shows `issuing guest-agent 'fs-freeze' command`
  (checked 2026-10-24).

> [!WARNING] There is no off-site copy of any VM
> The old `synology` datastore on PBS (17-month-old backups on a full share) and its `synology-pbs` storage and job on pve-srv-1 were retired on 2026-12-11. The Synology becomes the off-site copy when it moves out: plain storage that the home PBS reaches over Tailscale, verified and test-restored from home (plan: [4-storage/PBS §7](4-storage/PBS/README.md#7-offsite-to-synology)).

### Secrets: in git, encrypted

Docker services keep their secrets in git as `.env.sops` (SOPS + age), the Talos cluster as
`*.sops.yaml`. A repo-only rebuild recovers them: clone the repo, restore the **age private key**,
deploy. Run `./scripts/sops-check.sh` to see which Docker services still have plaintext-only
secrets; for those, recovery depends on a PBS restore of dock-prod or the Vaultwarden entries
(`homelab/<service>/…`).

Vaultwarden: a daily timer on dock-prod (`vaultwarden-backup.timer`, 08:00 Denver, installed by
`ansible/playbooks/vaultwarden/backup.yaml`) makes a consistent SQLite copy, encrypts the data folder
with age, **test-restores it every run** and reports through backup-report (alerts:
[Notifications.md](Notifications.md#backups-one-standard)). restic copies the backups to TrueNAS
every 12 h, and PBS has the whole VM. Until 2026-10-22 an n8n flow did this over SSH with a
password; it stopped silently when password SSH was turned off, unnoticed for 2 days.

> [!NOTE] TODO(owner): Is there an export of Vaultwarden (with the age key in it) stored outside
> pve-srv-1? The audit asks for one ([Audit-2026-10](audits/Audit-2026-10.md), "age private keys").

---

## Known gaps

| Gap | State |
|---|---|
| No off-site copy of VMs, NAS data or Longhorn backups | Open; waits on more storage ([Roadmap](Roadmap.md)) |
| PBS backups: encrypted on the Proxmox hosts since 2026-12-18 (older ones until pruned); no second copy of the PBS datastore yet | Encryption done; the second copy waits for the 40 TB pool |
| restic: nothing alerts if it stops succeeding | **Closed:** restic and its check report through `backup-report` (`restic-dock-prod`, `restic-check-dock-prod`, and the prune as `restic-prune-dock-prod`), so `BackupFailed`, `BackupStale` and `BackupNeverReported` cover it |
| PBS failed-task alerts | **Closed:** PBS sends its task results to ntfy `/pbs` (errors also to Discord) since 2026-11-30 (`ansible/playbooks/proxmox/notifications`), and `pbs-freshness` alerts on a VM whose newest snapshot is too old. Whether the exporter still reports `pbs_up 0` for the unmounted Synology datastore needs a look on the host |
| Restore drills cover little | A weekly drill restores Athena's newest PBS backup and boots it (`pbs-restore-drill`, Wed 12:00); Vaultwarden and Pocket ID test-restore on every run. Since 2026-12-17 a weekly restore canary also reads the newest dumps back out of restic and loads every Postgres dump into a throwaway container (`restore-canary`, Sun 14:30, #490). Nothing restores a whole Docker host yet (Audit-2026-12 R-07) |

What *does* alert today: every job in the table at the top, through `backup-report` and the three backup alerts; the Pocket ID snapshot also through healthchecks.io, if its ping URL is set; and the PBS jobs through Proxmox's and PBS's own notifications. The cluster's etcd and Longhorn backups through `BackupJobMissing` and `BackupJobNeverSucceeded`.

---

## The drill

Run it quarterly, and after any storage change. For each system: **(1)** confirm a recent
successful backup, **(2)** restore it somewhere throwaway, **(3)** check it works, **(4)** delete
the copy. Never restore over the live thing.

### PBS: restore a VM

1. Confirm: PBS UI → **Datastore → zfs-backups → Content**: a recent snapshot per VM, and its
   *Verify* state is OK (not just "present").
2. Restore: Proxmox UI → **pve-srv-1 → pbs → Backups** (for a Talos node: any mini PC → **pbs → Backups**, which shows the namespace `talos`) → pick the snapshot → **Restore** to a
   **new, unused VM ID**. Untick *Start after restore*, and before starting it disconnect its
   network card (VM → **Hardware → Network Device → Edit → Disconnect**), or it will clash with the
   live VM's IP.
3. Check: start it, open its console, it reaches a login prompt.
4. Delete the temporary VM.

### restic: restore a file

```sh
ssh hughboi@10.10.10.10
docker exec -it restic restic snapshots              # newest snapshot is < 12 h old
docker exec -it restic restic ls latest | head       # files are there
docker exec -it restic-check restic check --read-data-subset=10%
```

Restoring a path: [apps/docker/restic/README.md](../apps/docker/restic/README.md#restoring-files).
Before trusting restic, check the NFS share is really mounted (`mount | grep truenas`): an
unmounted share once made restic start an empty repository (issue #44).

### Athena from its dumps

For an Athena built fresh (BUILD Phase 5) when no PBS backup of VM 108 is left. `athena-dumps` writes, every night: `gitea.pgdump`, `gitea-data.tar.gz`, `semaphore.sql.gz`, `tofu-state.pgdump` and `bind9.tar.gz`, each age-encrypted, as `<date>T<time>-<name>.age`.

1. **Get the newest set.** dock-prod keeps the last 7 days in `/home/hughboi/backups/athena`. If dock-prod is gone too, they're in restic: restore that path (`/mnt/volumes/backups/athena` inside the snapshots) as in [apps/docker/restic/README.md](../apps/docker/restic/README.md#restoring-files), with the restic password from the offline kit.
2. **Copy them to the new Athena and decrypt** with the homelab or Mac age key: `age -d -i <key> <file>.age > <file>` for each.
3. **After `setup-athena`** (the containers exist, nothing in them yet), on Athena, in the order below. Each service's `.env` values come from its `.env.sops` (`scripts/sops-run.sh <service>` runs compose with them).
   - **OpenTofu state** (first: BUILD Phase 6 plans against it), as in [apps/docker/tofu-state](../apps/docker/tofu-state/README.md#backup-and-restore):
     ```sh
     docker exec -i tofu-state pg_restore -U tofu -d tofu_state --clean --if-exists < tofu-state.pgdump
     ```
   - **Gitea:** stop the `gitea` container, then
     ```sh
     docker exec -i gitea-postgres sh -c 'pg_restore -U "$POSTGRES_USER" -d "$POSTGRES_DB" --clean --if-exists' < gitea.pgdump
     sudo tar -xzf gitea-data.tar.gz -C /home/hughboi/data
     ```
     and start it again.
   - **Semaphore:** stop `semaphore`, then
     ```sh
     gunzip -c semaphore.sql.gz | docker exec -i semaphore-mysql sh -c 'MYSQL_PWD="$MYSQL_PASSWORD" mysql -u"$MYSQL_USER" "$MYSQL_DATABASE"'
     ```
     and start it again.
   - **BIND:** stop `bind9`, `sudo tar -xzf bind9.tar.gz -C /home/hughboi`, start it again.
4. **Check:** Gitea shows its issues and PRs; a Semaphore template runs; `dig @10.10.10.8 athena.hughboi.cc` answers; `scripts/tofu.sh vms` from the Mac says no changes.

Drilled on 2026-12-19, in throwaway containers without a network, from that morning's set: every database loads without an error, Gitea starts on its restored data and reports healthy, all 7 repositories pass `git fsck`, BIND accepts its configuration and loads its zones. Not drilled: the same on a freshly built Athena.

### Longhorn: restore a volume

`apps/kubernetes/talos/restore-drill.sh` does the whole thing (last result: PASS, 2026-10-20). By
hand and for a real app: [9-talos 6.5 / 6.6](9-talos/06-Storage-Longhorn.md).

### etcd: check the snapshot

The snapshot on TrueNAS is encrypted; read it back with `sops decrypt --input-type binary --output-type binary` on the Mac or Athena ([9-talos 12.9](9-talos/12-Operations.md#129-etcd-backups)).

```sh
kubectl -n kube-system get cronjob etcd-backup       # LAST SCHEDULE within a day
kubectl -n kube-system create job etcd-backup-now --from=cronjob/etcd-backup
kubectl -n kube-system logs job/etcd-backup-now -c store
```

A real restore is destructive; practice it on a throwaway cluster only:
[9-talos 12.9](9-talos/12-Operations.md#129-etcd-backups) and
[13 · etcd quorum lost](9-talos/13-Rebuild-DR.md#etcd-quorum-lost-two-or-three-control-planes-gone).

### Pocket ID

The daily check on Athena already test-restores the newest snapshot. Restoring for real:
[ansible/playbooks/docker/pocket-id-backup/README.md](../ansible/playbooks/docker/pocket-id-backup/README.md).

---

## Ad-hoc: back up a Docker named volume before a risky change

Not part of any automated layer: a manual safety net before moving a Docker service with real data
in a **named volume** (not a bind mount under `apps/docker/<service>/`, which restic already sees).

```sh
# 1. Find the volume name(s)
docker volume ls | grep <service>

# 2. Tar the volume to a host path (read-only, the container is untouched)
mkdir -p /home/hughboi/backups
docker run --rm -v <volume_name>:/data:ro -v /home/hughboi/backups:/backup alpine \
  tar czf /backup/<volume_name>_$(date +%Y%m%d_%H%M%S).tar.gz -C /data .

# 3. Check it isn't tiny before doing anything destructive
ls -la /home/hughboi/backups/
```

**Restore** into an empty volume:
```sh
docker run --rm -v <volume_name>:/data -v /home/hughboi/backups:/backup alpine \
  tar xzf /backup/<the-backup-file>.tar.gz -C /data
```

Before deploying a compose file from a new directory, check the **volume name Compose will use**:
it's the project name (the directory's name by default) plus the volume's short name. A mismatch
silently creates a new, empty volume.

```sh
cd apps/docker/<service> && docker compose config | tail -5   # resolved volume names
```

These tarballs live in `/home/hughboi/backups`, so restic picks them up while they exist. Delete
them once the change is confirmed working.
