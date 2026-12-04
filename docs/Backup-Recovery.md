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
| Athena (108), dock-prod (110) VM images | **PBS** `daily-docker-hosts` | `zfs-backups` on pve-srv-1 | daily 04:30 | PBS verify; `pbs-freshness` hourly (newest snapshot ≤ 26 h) | pbs (+ Proxmox's own → proxmox) |
| Talos nodes (901-906), whole VMs including the Longhorn disks | **PBS** `talos-nodes` (mini-PC cluster, added 2026-11-30) | `zfs-backups`, namespace `talos` | daily 05:30 | PBS verify; `pbs-freshness` hourly on pve-srv-2 (newest snapshot ≤ 26 h) | pbs |
| tailscale-gateway (1000) | **PBS** weekly job | `zfs-backups` | Sun 05:30 | `pbs-freshness` (≤ 8 days) | pbs |
| dock-prod `/home/hughboi` (bind mounts **and** everything below that lands in `backups/`; minus media and caches, see `apps/docker/restic/excludes.txt`) | **restic** (`apps/docker/restic`) | TrueNAS NFS `The Archive/Restic` | every 12 h; check 10 %/day | restic check | restic |
| Vaultwarden | `vaultwarden-backup.timer` (`ansible/playbooks/vaultwarden/backup.yaml`) | dock-prod `data/vaultwarden/backups` → restic | daily 08:00 | **test-restore every run** | vaultwarden |
| Pocket ID | `pocket-id-snapshot` (15 min) + daily check (`docker/pocket-id-backup`) | Athena `backups/pocket-id` (+ Athena PBS) | 15 min | **test-restore daily** | pocket-id |
| Postgres: Home Assistant, Paperless · MariaDB: Romm, Grimmory · MySQL: ezBookkeeping · Mongo: UniFi | `dock-prod-dumps.timer` (`docker/db-dumps`): real dumps, not live files | `backups/dumps/<date>` → restic, 7 days | daily 23:30 | each dump read back (`pg_restore --list`, "Dump completed", archive listed) | the app's name |
| Paperless documents | same job: `document_exporter` + data/media volumes | same | daily 23:30 | manifest present | paperless |
| Named volumes (outside restic): mealie, hoarder, romm resources | same job: tar of the volume | same | daily 23:30 | archive listed | the app's name |
| Every other SQLite db under `/home/hughboi/data` (grafana, jellyfin, n8n, freshrss, syncthing, …) | same job: SQLite online backup | same | daily 23:30 | `quick_check` | backups |
| Athena: Gitea (DB + repos/config), Semaphore DB, BIND zones | `athena-dumps.timer` (`backup/host-backups`), **age-encrypted**, pushed write-only to dock-prod | dock-prod `backups/athena` → restic | daily 23:15 | dumps read back | gitea, semaphore, bind9 |
| Proxmox host config (`/etc/pve`, network, ssh, apt, …) on every Proxmox host (pve-srv-1 to 4, all four in `BackupNeverReported`) | `pve-config-backup.timer` (`backup/host-backups`), **age-encrypted**, pushed write-only to dock-prod | dock-prod `backups/pve-srv-N` → restic | daily 00:45 | size check | proxmox |
| Immich (both) | Immich's own nightly DB dump, and since 2026-12-01 a checked `pg_dump` of each instance in `dock-prod-dumps` | `immich/upload/backups` and `backups/dumps` → restic; Immich-eros on TrueNAS | daily | the dump is listed with `pg_restore` | `immich-home`, `immich-eros` on backup-report |
| UniFi | controller autobackup `.unf` + the Mongo dump above | `data/unifi/backup` → restic | ~2 days | – | unifi |
| Restore drill: a whole VM from PBS | `pbs-restore-drill.timer` on pve-srv-1 (`backup/pbs-restore-drill`): the newest backup of Athena restored to scratch VM 9900, booted with its network unplugged, guest agent checked, deleted | – | weekly, Wed 12:00 | **restore + boot every run** | pbs |
| Talos: the cluster's own backups, **paused since 2026-11-30** (failing since 2026-11-28, probably because the TrueNAS pool is nearly full; back on when the 40 TB pool is in) | Longhorn `backup-daily` (taken out of `apps/kubernetes/talos/platform/longhorn/recurring-jobs.yaml`) + etcd CronJob (`suspend: true`) | TrueNAS `The Archive/talos` | was nightly | Longhorn drill 10-20 | none while paused (`BackupJobMissing` is commented out); the PBS `talos-nodes` job above stands in |
| Secrets | SOPS + age in git | Gitea + every clone (+ GitHub mirror, **stale since 2026-08-12**) | every commit | – | – |
| The age private keys | Vaultwarden + paper | – | – | – | – |

**Restore the encrypted ones:** `age -d -i <homelab or Mac age key> <file>.age > <file>`, then
`pg_restore` / `mysql` / `tar -xzf` as usual.

> [!CAUTION] Still no off-site copy, and the photos have no verified second copy
> Everything above ends on pve-srv-1 (PBS disks, TrueNAS disks). TrueNAS ZFS snapshots were seen
> only on the Restic dataset (daily) and Liyah (weekly); the photo datasets (Epoch-1/2, Eros) and
> Music have none that could be verified. Open work: TrueNAS snapshot tasks on every dataset, the
> GitHub mirror token (#175), and the off-site copy below.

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
| Photos: `The Archive/Epoch-1`, `Epoch-2` (Immich), `Liyah` (Immich-eros) | Romm games |
| `Eros` (irreplaceable, confirmed); `Music`: undecided, depends on its size | PBS VM images (the restic copy + git rebuild the VMs) |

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
| `daily-docker-hosts` | daily 04:30 | 108 (Athena), 110 (dock-prod) | `pbs` | `keep-top`: 7 daily, 8 weekly, 12 monthly, 1 yearly |
| `backup-3ac2f4e0-0b5b` | weekly Sun 05:30 | 1000 (tailscale-gateway) | `pbs` | `keep-top` (same as above) |
| `talos-nodes` (mini-PC cluster) | daily 05:30 | 901-906 (Talos) | `pbs`, namespace `talos` | `keep-talos`: 7 daily, 4 weekly |
| `backup-41605da9-bb21` | weekly Sun 06:00 | 110 (dock-prod) | `synology-pbs` | **disabled** (`enabled: 0`), see below |

**Backup window: 04:30-09:00** (changed 2026-10-25 from 01:00): the owner is often up until ~4 am
and never between 4 and 9, and a PBS backup locks the VM (no config changes) and reads its whole
disk for about an hour. The small jobs (restic 00:00/12:00, database dumps 23:30, Athena dumps
23:15, Proxmox config 00:45, Vaultwarden 08:00) take seconds and don't lock anything, so they
stay where they are. Change a PBS schedule: edit the job in `proxmox/backup-jobs.json` on a branch (`scripts/pve-backup-jobs.sh` shows the difference), open a PR and merge: since 2026-12-01 the merge applies it (Semaphore template `proxmox-jobs`), and the run fails unless the live jobs then match. The same goes for `proxmox/pbs-jobs.json` (retention, verify, garbage collection). A change made in the UI is found by the hourly drift check (checks `pve-backup-jobs` and `pbs-jobs`, alert ConfigDrift after two hours); the next merge that touches the file puts it back, and `scripts/pve-backup-jobs.sh` (no arguments) shows it any time.

A Talos VM backup is a crash-consistent copy of each node, taken at slightly different moments: it brings the volumes' data back, but a restored control plane can need the etcd recovery steps of the runbook (chapter 13). It stands in for the cluster's own backups to TrueNAS, which are paused until the 40 TB pool is in.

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

> [!NOTE] The `synology-pbs` job was kept enabled on purpose on 2026-10-25 (the weekly failure message was the reminder). In `proxmox/backup-jobs.json` it is disabled today (`enabled: 0`), so nothing reminds any more: it has to be turned back on, or removed, when the Synology question is decided.

> [!WARNING] Off-site (Synology) is not working
> `/mnt/synology` isn't mounted on PBS, so the `synology-pbs` job failed (last attempt failed
> 2026-10-18; the job is disabled now), and the Synology volume is ~99.5 % full anyway. Details and the fix:
> [4-storage/PBS §7](4-storage/PBS/README.md#7-offsite-to-synology). Until it's fixed or removed,
> there is **no off-site copy of any VM**.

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
> pve-srv-1? The audit asks for one ([Audit-2026-10](Audit-2026-10.md), "age private keys").

---

## Known gaps

| Gap | State |
|---|---|
| No off-site copy of VMs, NAS data or Longhorn backups | Open; waits on more storage ([Roadmap](Roadmap.md)) |
| The cluster's own backups (Longhorn, etcd) are paused | Since 2026-11-30, until the 40 TB pool is in; the daily PBS backup of the Talos VMs stands in |
| PBS backups are not encrypted, and there is no second copy of the PBS datastore | Open; both wait for the 40 TB pool |
| restic: nothing alerts if it stops succeeding | **Closed:** restic and its check report through `backup-report` (`restic-dock-prod`, `restic-check-dock-prod`), so `BackupFailed`, `BackupStale` and `BackupNeverReported` cover it |
| PBS failed-task alerts | **Closed:** PBS sends its task results to ntfy `/pbs` (errors also to Discord) since 2026-11-30 (`ansible/playbooks/proxmox/notifications`), and `pbs-freshness` alerts on a VM whose newest snapshot is too old. Whether the exporter still reports `pbs_up 0` for the unmounted Synology datastore needs a look on the host |
| No scheduled restore drill for PBS or restic | Vaultwarden and Pocket ID test-restore on every run; nothing restores a VM or a restic path on a schedule. The scheduled jobs (`.gitea/workflows/scheduled.yaml`) have no restore check; the old `backup-verify` playbook never worked and is retired (`ansible/playbooks/_sunset/backup-verify`) |
| `docker/volume-backup` (named volumes → TrueNAS) | Exists, runs only by hand |

What *does* alert today: every job in the table at the top, through `backup-report` and the three backup alerts; the Pocket ID snapshot also through healthchecks.io, if its ping URL is set; and the PBS jobs through Proxmox's and PBS's own notifications. The cluster's `BackupJobMissing` rule for the etcd CronJob is commented out while that job is paused.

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

### Longhorn: restore a volume

`apps/kubernetes/talos/restore-drill.sh` does the whole thing (last result: PASS, 2026-10-20). By
hand and for a real app: [9-talos 6.5 / 6.6](9-talos/06-Storage-Longhorn.md). While the Longhorn backups are paused (since 2026-11-30) no new backups are made on a schedule, so the drill only proves the ones that already exist.

### etcd: check the snapshot

The CronJob is suspended since 2026-11-30 (`suspend: true` in `apps/kubernetes/talos/platform/etcd-backup/etcd-backup.yaml`), so *LAST SCHEDULE* stays old until it is switched back on; a job made by hand as below still runs, and may fail the way the scheduled ones did since 2026-11-28.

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
