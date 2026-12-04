# volume-backup

Backs up named Docker volumes to TrueNAS NFS as timestamped `.tar.gz` archives.

## What it does

Tars each named Docker volume into `/mnt/truenas/docker-volume-backups/`, keeps the last 7 backups per volume, and prunes older ones. Runs as a **hot backup** — containers are not stopped.

## Run

```sh
(cd ansible && ansible-playbook playbooks/docker/volume-backup/main.yaml -l dock-prod)   # by hand from the Mac
```

## Notes

- **Not for databases** — use the dedicated database backups for any database volume (`vaultwarden/backup.yaml`, `docker/db-dumps`). Those handle consistency properly. This is for stateless/config volumes (app data, configs, uploads).
- Volumes skipped by default: redis caches and Elasticsearch volumes (`romm_redis_data`, `archivist-redis`, `archivist-es`, `redis`)
- Add any other volatile/unimportant volumes to `skip_volumes` in vars

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `.gitea/workflows/scheduled.yaml`; run it by hand. The nightly backups of dock-prod are the `docker/db-dumps` timer plus restic; note that `/mnt/truenas/docker-volume-backups` is not one of the NFS mounts in `ansible/playbooks/docker/nfs-mounts/mounts.yaml`.

## Target

`docker` group, limited to `dock-prod` (`10.10.10.10`)
