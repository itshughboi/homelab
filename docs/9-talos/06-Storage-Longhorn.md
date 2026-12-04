# 6. Storage: Longhorn and backups

Goal: `kubectl` can create PVCs that survive a worker dying, every volume is backed up nightly to
TrueNAS, and you have **proved** a backup restores.

> [!WARNING] **Backups are paused since 2026-11-30.** The nightly Longhorn job `backup-daily` is commented out in `platform/longhorn/recurring-jobs.yaml` and the etcd backup CronJob is suspended (chapter 12.9). Both had been failing since 2026-11-28, probably because the TrueNAS pool they write to is nearly full; they come back when the new 40 TB pool is in. Until then the only backup of the volumes is the daily PBS backup of the six Talos VMs (whole VMs, the Longhorn disks too: `proxmox/backup-jobs.json`, job `talos-nodes`). Sections 6.3 to 6.6 describe the setup as it runs when it is on.

## 6.1 How it fits together

```text
pod ──► PVC (StorageClass "longhorn") ──► Longhorn volume (iSCSI block device on the pod's node)
                                             ├── replica on w1:/var/mnt/longhorn  (100 GB data disk)
                                             └── replica on w2:/var/mnt/longhorn  (2 replicas, spread over w1-w3)
nightly 09:00 UTC ──► snapshot ──► backup (incremental) ──► NFS 10.10.40.5:/mnt/The Archive/talos  (paused)
```

- Each worker has a **dedicated 100 GB data disk** (`scsi1`, made by Terraform, [chapter 2](02-Build-From-Code.md)) that Talos mounts at
  `/var/mnt/longhorn` (`UserVolumeConfig` in `talos/lab/patches/worker.yaml`). OS and data never share a disk.
- **2 replicas** on three workers (one worker per Proxmox host): any one host can die without losing data (`defaultReplicaCount: 2` in the values).
- The Talos image carries `iscsi-tools` and `util-linux-tools`: Longhorn presents volumes over iSCSI
  and uses `fstrim`/`nsenter`.

## 6.2 Install

Longhorn's pods need host access, so its namespace must allow privileged pods (Talos enforces
`baseline` by default):

```bash
kubectl create namespace longhorn-system
kubectl label namespace longhorn-system pod-security.kubernetes.io/enforce=privileged

helm repo add longhorn https://charts.longhorn.io && helm repo update longhorn
helm install longhorn longhorn/longhorn -n longhorn-system --version 1.13.0 \
  -f apps/kubernetes/talos/platform/longhorn/values.yaml --wait --timeout 10m
```

`platform/longhorn/values.yaml`, explained:

| Setting | Value | Why |
|---|---|---|
| `defaultSettings.defaultDataPath` | `/var/mnt/longhorn` | The dedicated data disk |
| `defaultReplicaCount`, `persistence.defaultClassReplicaCount` | 2 | Two copies on different workers; with one worker per host they survive any one host |
| `storageMinimalAvailablePercentage` | 10 | Stop scheduling replicas when a disk is 90% full |
| `storageOverProvisioningPercentage` | 400 | **Lab only**: ~55 mostly-empty 5 GiB volumes on 100 GB disks. Size real disks for real data instead |
| `upgradeChecker` | false | No phoning home |
| `persistence.defaultClass` | true | `longhorn` is the default StorageClass |
| `metrics.serviceMonitor.enabled` | true | Prometheus scrapes Longhorn (chapter 10) |
| `networkPolicies.metricsScrapeSources` | Prometheus pods in `monitoring` | Since 1.13 the chart locks `longhorn-manager` to Longhorn's own pods, which **silently drops** Prometheus' scrapes. This allows exactly Prometheus |
| `preUpgradeChecker.jobEnabled` | false | Argo CD renders the chart (no `helm upgrade`), so the hook would run on every sync |
| `defaultBackupStore.backupTarget` | `nfs://10.10.40.5:/mnt/The Archive/talos` | Nightly backups (6.4), TrueNAS on the storage VLAN; the space in the path is fine |

*Verify:*

```bash
kubectl -n longhorn-system get pods                 # all Running (managers only on workers)
kubectl get storageclass                            # longhorn (default)
kubectl -n longhorn-system get nodes.longhorn.io    # w1, w2, w3: Ready, Schedulable
```

UI: **https://longhorn.talos.hughboi.cc** (after chapter 7), showing volumes, replicas, backups.

Quick test:

```bash
kubectl create namespace pvc-test
kubectl -n pvc-test apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: test}
spec: {accessModes: [ReadWriteOnce], resources: {requests: {storage: 1Gi}}}
EOF
kubectl -n pvc-test get pvc test        # Bound (Longhorn creates the volume immediately)
kubectl delete namespace pvc-test
```

## 6.3 The backup target: a TrueNAS NFS share

On TrueNAS (`10.10.10.5`), once:

1. **Dataset:** `The Archive/talos` (mounted at `/mnt/The Archive/talos`).
2. **User:** a local user `talos` that **cannot log in** (no password, shell `nologin`, no SMB).
   It only exists to own the files. Tracked in issue #79.
3. **NFS share** on the dataset, *Advanced*: **Mapall User = `talos`**, Mapall Group = `talos`.
   Every write from any client becomes `talos`, so Longhorn (root on the nodes) can write, and
   nothing on the share is owned by root.
4. **Networks/Hosts:** only the workers' addresses (the share is mounted at `10.10.40.5`, TrueNAS on the storage VLAN). NFS
   trusts the client's IP address: this list *is* the access control.
5. Dataset permissions: owner `talos`, read/write.

> [!NOTE]
> NFS needs **no password**. With AUTH_SYS NFS doesn't authenticate users; it maps each request
> to the Mapall user based on the client IP.

Point Longhorn at it: the Helm value above, or by hand
`kubectl -n longhorn-system patch backuptarget default --type merge -p '{"spec":{"backupTargetURL":"nfs://10.10.40.5:/mnt/The Archive/talos"}}'`.

*Verify:* `kubectl -n longhorn-system get backuptarget default` shows `AVAILABLE true`.

> [!WARNING]
> `AVAILABLE true` only means Longhorn could **mount** the share, not that it can **write** to it.
> The first restore drill here failed with `mkdir …/backupstore: permission denied` while the
> target said "available". Only a real backup proves it: 6.5.

## 6.4 Nightly backups

`platform/longhorn/recurring-jobs.yaml`:

| Job | Task | When (UTC) | Keeps | Applies to |
|---|---|---|---|---|
| `backup-daily` (**paused**: commented out in the file since 2026-11-30) | Snapshot + incremental backup to the target | 09:00 daily (3 AM Denver) | 7 | Group `default` = every volume without its own job labels |
| `trim-weekly` | `fstrim` inside the volume | Sundays 10:00 | – | Groups `default` and `no-backup` (volumes not worth backing up: Prometheus) |

The first run (2026-10-20) backed up all 42 attached volumes, 8.7 GiB in total, in under 9 minutes.
Later runs only send changed blocks.

> [!IMPORTANT]
> **Detached volumes are skipped.** A parked app (replicas 0) is only protected by the backups taken
> while it was running. Before parking an app that holds real data, back it up manually
> (Longhorn UI → Volume → *Create Backup*).

Check the last run:

```bash
kubectl -n longhorn-system get backups.longhorn.io \
  -o custom-columns=VOLUME:.status.volumeName,STATE:.status.state,AT:.status.backupCreatedAt | sort -k3 | tail
```

## 6.5 Restore drill (do this, regularly)

A backup you haven't restored is a hope, not a backup. The drill writes known data, backs it up,
restores it into a **new** volume and compares checksums. The shortcut
`apps/kubernetes/talos/restore-drill.sh` does exactly this; by hand:

```bash
kubectl create namespace restore-drill
# 1. a volume with 64 MiB of random data and its checksum
kubectl -n restore-drill apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: src}
spec: {accessModes: [ReadWriteOnce], storageClassName: longhorn, resources: {requests: {storage: 1Gi}}}
---
apiVersion: v1
kind: Pod
metadata: {name: writer}
spec:
  securityContext: {runAsNonRoot: true, runAsUser: 65534, fsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: busybox:1.37.0
      command: [sh, -c, 'dd if=/dev/urandom of=/data/blob bs=1M count=64 && sync && sha256sum /data/blob | tee /data/blob.sha256 && sleep 3600']
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: d, mountPath: /data}]
  volumes: [{name: d, persistentVolumeClaim: {claimName: src}}]
EOF
kubectl -n restore-drill logs -f writer          # prints the sha256; Ctrl+C
VOL=$(kubectl -n restore-drill get pvc src -o jsonpath='{.spec.volumeName}')

# 2. snapshot, then back the snapshot up
kubectl apply -f - <<EOF
apiVersion: longhorn.io/v1beta2
kind: Snapshot
metadata: {name: drill, namespace: longhorn-system}
spec: {volume: $VOL, createSnapshot: true}
---
apiVersion: longhorn.io/v1beta2
kind: Backup
metadata: {name: drill, namespace: longhorn-system, labels: {backup-volume: $VOL}}
spec: {snapshotName: drill}
EOF
kubectl -n longhorn-system get backups.longhorn.io drill -w     # wait for Completed; Ctrl+C
URL=$(kubectl -n longhorn-system get backups.longhorn.io drill -o jsonpath='{.status.url}')

# 3. restore into a NEW volume: a StorageClass whose fromBackup is that backup
kubectl apply -f - <<EOF
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata: {name: restore-drill}
provisioner: driver.longhorn.io
reclaimPolicy: Delete
parameters: {numberOfReplicas: "2", staleReplicaTimeout: "30", fromBackup: "$URL"}
EOF
kubectl -n restore-drill apply -f - <<'EOF'
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: restored}
spec: {accessModes: [ReadWriteOnce], storageClassName: restore-drill, resources: {requests: {storage: 1Gi}}}
---
apiVersion: v1
kind: Pod
metadata: {name: reader}
spec:
  restartPolicy: Never
  securityContext: {runAsNonRoot: true, runAsUser: 65534, fsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: busybox:1.37.0
      command: [sh, -c, 'sha256sum /data/blob; cat /data/blob.sha256']
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: d, mountPath: /data}]
  volumes: [{name: d, persistentVolumeClaim: {claimName: restored}}]
EOF
kubectl -n restore-drill logs reader       # after it Completed: both lines show the same sha256

# 4. clean up (deleting the Backup object also deletes it from the NAS)
kubectl delete namespace restore-drill; kubectl delete storageclass restore-drill
kubectl -n longhorn-system delete backups.longhorn.io/drill snapshots.longhorn.io/drill
```

**Result 2026-10-20:** PASS. Backup 14 s, restore + read 77 s for 64 MiB over NFS.

## 6.6 Restoring a real app's volume

1. Scale the app to 0 (`kubectl -n <ns> scale deploy --all --replicas=0`), so nothing writes.
2. Longhorn UI → **Backup** → the volume → pick a backup → **Restore**. Name the new volume, e.g.
   `<app>-restored`.
3. Either swap the data in (mount both volumes in a temporary pod and copy), or point the app's
   PVC at the restored volume: in the Longhorn UI, *Create PV/PVC* on the restored volume with the
   app's PVC name, after deleting the old PVC.
4. Scale the app back up and check it.

For databases, an application-level dump (e.g. `pg_dump`) is a better restore point than a
block-level copy taken while the database was running.

## 6.7 A second target (S3, planned)

Longhorn supports several **BackupTarget** objects. A volume backs up to the target named by its
`backupTargetName` (a StorageClass parameter; `default` otherwise). For S3 on TrueNAS: create the
bucket and an access key, store them with
`secret.sh put platform longhorn-system longhorn-s3 AWS_ACCESS_KEY_ID AWS_SECRET_ACCESS_KEY AWS_ENDPOINTS`,
add a `BackupTarget` named `s3` with `backupTargetURL: s3://<bucket>@us-east-1/` and
`credentialSecret: longhorn-s3`, then prove it with `restore-drill.sh s3`.

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| Prometheus target `longhorn-backend` "context deadline exceeded" | The chart's NetworkPolicy blocks Prometheus | `networkPolicies.metricsScrapeSources` (above) |
| Backup `permission denied` | NFS share squashes root / dataset not writable | Mapall user + dataset permissions (6.3) |
| Volume `Degraded` after a node reboot | A replica is rebuilding | Wait for `healthy` before touching the next node (chapter 12) |
| PVC `Pending` | No space under the over-provisioning limit, or a node isn't schedulable | Longhorn UI → Node; `kubectl describe pvc` |
| Postgres `initdb: directory … not empty` | `lost+found` at the volume root | `PGDATA=/var/lib/postgresql/data/pgdata` (a subdirectory) |
| `permission denied` writing a volume | Non-root image, root-owned filesystem | Pod `fsGroup` (+ `fsGroupChangePolicy: OnRootMismatch`) |

Next: [7 · Ingress, certificates and DNS](07-Certificates-DNS-Ingress.md)
