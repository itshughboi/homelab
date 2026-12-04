#!/usr/bin/env bash
# Longhorn backup/restore drill: proves a backup on the backup target restores to identical data.
#
#   source talos/lab/env.sh && apps/kubernetes/talos/restore-drill.sh [backup-target]
#
#   1. writes 64 MiB of random data to a fresh volume and records its sha256
#   2. snapshots it and backs it up to the backup target ("default" = TrueNAS NFS)
#   3. restores that backup into a NEW volume (StorageClass fromBackup) and compares the sha256
#   4. deletes everything it created, including the test backup on the target (KEEP=1 keeps it)
#
# The restore time it prints is a rough RTO for this target. Run it after changing backup targets,
# Longhorn upgrades, or TrueNAS changes - a backup you haven't restored isn't a backup.
set -euo pipefail
TARGET=${1:-default}
NS=restore-drill; LH=longhorn-system; ID=drill-$(date +%s); RESTORE_SC=$ID-restore; SRC_SC=longhorn
kubectl get --raw /readyz >/dev/null || { echo "no cluster - source talos/lab/env.sh first"; exit 1; }
[[ $(kubectl -n $LH get backuptarget "$TARGET" -o jsonpath='{.status.available}' 2>/dev/null) == true ]] \
  || { echo "backup target '$TARGET' is missing or not available"; exit 1; }

vol=""
cleanup() {
  if [[ ${KEEP:-0} == 1 ]]; then echo "KEEP=1: left namespace $NS, StorageClasses $ID-*, backup $ID"; return; fi
  echo ">>> cleanup"
  kubectl delete namespace $NS --ignore-not-found --wait=false >/dev/null
  kubectl delete storageclass "$RESTORE_SC" "$ID-src" --ignore-not-found >/dev/null
  kubectl -n $LH delete backups.longhorn.io "$ID" --ignore-not-found --wait=false >/dev/null
  kubectl -n $LH delete snapshots.longhorn.io "$ID" --ignore-not-found --wait=false >/dev/null
  if [[ -n $vol ]]; then   # the test volume's backup folder on the target
    kubectl -n $LH get backupvolumes.longhorn.io -o json |
      jq -r --arg v "$vol" '.items[] | select(.spec.volumeName == $v or (.metadata.name | startswith($v))) | .metadata.name' |
      xargs -r kubectl -n $LH delete backupvolumes.longhorn.io --wait=false >/dev/null || true
  fi
}
trap cleanup EXIT

# poll <timeout-s> <what> <cmd...>: every 3s until cmd prints OK...; FAIL... aborts immediately
poll() {
  local t=$1 what=$2 out=""; shift 2
  for ((s = 0; s <= t; s += 3)); do
    out=$("$@" 2>/dev/null || true)
    [[ $out == OK* ]] && return 0
    [[ $out == FAIL* ]] && { echo "!!! $what: $out"; exit 1; }
    sleep 3
  done
  echo "!!! $what: timed out after ${t}s (${out:-no status})"; exit 1
}
kapply() {   # kubectl apply from stdin; drops Longhorn's harmless "domain-qualified finalizer" warning
  local err
  if ! err=$(kubectl apply -f - 2>&1 >/dev/null); then echo "$err" >&2; return 1; fi
  [[ -z $err ]] || grep -v 'domain-qualified finalizer' <<<"$err" >&2 || true
}
pod_done() {   # pod_done <pod> <expect-phase>
  local p; p=$(kubectl -n $NS get pod "$1" -o json)
  local phase; phase=$(jq -r '.status.phase' <<<"$p")
  local why; why=$(jq -r '[.status.containerStatuses[]?.state.waiting.reason // empty] | join(",")' <<<"$p")
  [[ $phase == "$2" ]] && { echo OK; return; }
  [[ $phase == Failed || $why =~ (ImagePull|CrashLoop|CreateContainerConfig|ErrImage) ]] && echo "FAIL phase=$phase $why"
  return 0
}
pod() {   # pod <name> <claim> <shell command>   (restricted-PSA compliant busybox pod)
  kapply <<EOF
apiVersion: v1
kind: Pod
metadata: {name: $1, namespace: $NS}
spec:
  restartPolicy: Never
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, fsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: c
      image: busybox:1.37.0
      command:
        - sh
        - -c
        - |
          $3
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: d, mountPath: /data}]
  volumes: [{name: d, persistentVolumeClaim: {claimName: $2}}]
EOF
}
pvc() {   # pvc <name> <storageclass>
  kapply <<EOF
apiVersion: v1
kind: PersistentVolumeClaim
metadata: {name: $1, namespace: $NS}
spec: {accessModes: [ReadWriteOnce], storageClassName: $2, resources: {requests: {storage: 1Gi}}}
EOF
}

echo ">>> 1/4 write test data (target: $TARGET)"
kubectl create namespace $NS >/dev/null
if [[ $TARGET != default ]]; then   # volumes back up to the target named in their StorageClass
  SRC_SC=$ID-src
  kapply <<EOF
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata: {name: $SRC_SC}
provisioner: driver.longhorn.io
reclaimPolicy: Delete
parameters: {numberOfReplicas: "2", staleReplicaTimeout: "30", backupTargetName: "$TARGET"}
EOF
fi
pvc src "$SRC_SC"
pod writer src 'dd if=/dev/urandom of=/data/blob bs=1M count=64 2>/dev/null && sync && sha256sum /data/blob | cut -d" " -f1 | tee /data/blob.sha256 && sleep 3600'
poll 120 "writer pod" pod_done writer Running
poll 60 "test data" sh -c "kubectl -n $NS logs writer | grep -qE '^[0-9a-f]{64}$' && echo OK"
sum=$(kubectl -n $NS logs writer | head -1)
vol=$(kubectl -n $NS get pvc src -o jsonpath='{.spec.volumeName}')
echo "    volume $vol, sha256 ${sum:0:16}..."

echo ">>> 2/4 snapshot + backup"
t0=$(date +%s)
kapply <<EOF
apiVersion: longhorn.io/v1beta2
kind: Snapshot
metadata: {name: $ID, namespace: $LH}
spec: {volume: $vol, createSnapshot: true}
EOF
poll 120 "snapshot" sh -c "kubectl -n $LH get snapshots.longhorn.io $ID -o json | jq -r 'if .status.readyToUse then \"OK\" elif (.status.error // \"\") != \"\" then \"FAIL \" + .status.error else \"\" end'"
kapply <<EOF
apiVersion: longhorn.io/v1beta2
kind: Backup
metadata: {name: $ID, namespace: $LH, labels: {backup-volume: $vol}}
spec: {snapshotName: $ID}
EOF
poll 600 "backup" sh -c "kubectl -n $LH get backups.longhorn.io $ID -o json | jq -r 'if .status.state == \"Completed\" then \"OK\" elif .status.state == \"Error\" then \"FAIL \" + (.status.error // \"\") else \"\" end'"
url=$(kubectl -n $LH get backups.longhorn.io $ID -o jsonpath='{.status.url}')
t1=$(date +%s); echo "    backup completed in $((t1 - t0))s"

echo ">>> 3/4 restore into a new volume"
kapply <<EOF
apiVersion: storage.k8s.io/v1
kind: StorageClass
metadata: {name: $RESTORE_SC}
provisioner: driver.longhorn.io
reclaimPolicy: Delete
parameters: {numberOfReplicas: "2", staleReplicaTimeout: "30", fromBackup: "$url"}
EOF
pvc restored "$RESTORE_SC"
pod reader restored 'sha256sum /data/blob | cut -d" " -f1; cat /data/blob.sha256'
poll 900 "restore + read" pod_done reader Succeeded
t2=$(date +%s)

echo ">>> 4/4 verify"
got=$(kubectl -n $NS logs reader)
if [[ $(sed -n 1p <<<"$got") == "$sum" && $(sed -n 2p <<<"$got") == "$sum" ]]; then
  echo "PASS: restored data matches (sha256 ${sum:0:16}...). backup $((t1 - t0))s, restore+read $((t2 - t1))s"
else
  echo "FAIL: checksum mismatch - expected $sum, got: $(tr '\n' ' ' <<<"$got")"; exit 1
fi
