# nfs-health

Verifies NFS mounts across all hosts are mounted, readable, and writable. Attempts to remount stale mounts and alerts if any fail to recover.

## What it does

Reads `/etc/fstab` on each host, finds all NFS entries, and for each:
1. Checks it's actually mounted (not just in fstab)
2. Runs a read test (detects stale NFS handles)
3. Runs a write test if not mounted read-only
4. Attempts remount if the check fails

Sends ntfy urgent alert if any mount fails to recover.

## Run

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/nfs-health/main.yaml)   # by hand from the Mac
```

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `.gitea/workflows/scheduled.yaml`; run it by hand. NFS mounts (the TrueNAS shares on dock-prod, listed in `ansible/playbooks/docker/nfs-mounts/mounts.yaml`) silently go stale after network interruptions — this catches it before services fail.
