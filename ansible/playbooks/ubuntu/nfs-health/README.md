---
tags: [area/ansible, type/readme]
---

# nfs-health

Checks that the NFS mounts on every host are mounted, readable and writable, and sends ntfy when one is not. It changes nothing unless asked: with `-e remount=true` it also re-mounts what failed.

## What it does

Reads `/etc/fstab` on each host, finds all NFS entries, and for each:
1. Checks it's actually mounted (not just in fstab)
2. Runs a read test (detects stale NFS handles)
3. Runs a write test if not mounted read-only
4. Only with `remount=true`: lazily unmounts and re-mounts a mount that failed. Containers using that mount keep the dead handle until they are restarted.

Sends an urgent ntfy when a mount fails its test.

## Run

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/nfs-health/main.yaml)   # by hand from the Mac
```

## Schedule

Not scheduled. Semaphore template `nfs-health` (it asks for `remount`), or by hand. NFS mounts (the TrueNAS shares on dock-prod, listed in `ansible/playbooks/docker/nfs-mounts/mounts.yaml`) silently go stale after network interruptions — this catches it before services fail.
