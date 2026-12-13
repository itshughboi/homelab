#!/usr/bin/env bash
# RomM database restore drill (Audit-2026-12-09 R-23): proves the newest nightly dump restores.
#
#   source talos/lab/env.sh && apps/kubernetes/talos/apps/romm/restore-drill.sh [romm-<date>.sql.sops]
#   FETCH=only ... restore-drill.sh            stop after decrypting: ./romm.sql for a real restore (README)
#
#   1. a short-lived pod in namespace romm mounts the Gaming share read-only (claim romm-gaming; only
#      the Talos nodes may mount it) and hands over the newest dump, or the one named
#   2. sops decrypts it here (the homelab or the Mac age key)
#   3. a scratch MariaDB pod (same image as production, data in memory, no Service) loads it
#   4. every table's row count, live database against the restored copy, and the verdict
#   5. its pods are deleted and the decrypted dump with them, whatever happens
# Production is only read. Run it from Athena or the Mac (kubectl, sops, the age key). Monthly, and
# after a MariaDB upgrade or a change to db-backup.yaml.
set -euo pipefail
NS=romm; ID=romm-drill-$(date +%s); WANT=${1:-}
tmp=$(mktemp -d)
cleanup() { kubectl -n $NS delete pod "$ID-fetch" "$ID-db" --ignore-not-found --wait=false >/dev/null 2>&1 || true; rm -rf "$tmp"; }
trap cleanup EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

kubectl get --raw /readyz >/dev/null 2>&1 || fail "no cluster: source talos/lab/env.sh first"
command -v sops >/dev/null || fail "sops not found"
IMG=$(kubectl -n $NS get deploy romm-mariadb -o jsonpath='{.spec.template.spec.containers[0].image}')
[[ -n $IMG ]] || fail "could not read the MariaDB image from the cluster"
kubectl -n $NS get pvc romm-gaming >/dev/null 2>&1 || fail "no claim romm-gaming (gaming-volume.yaml) in namespace $NS"

echo ">>> 1. fetch the dump"
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $ID-fetch, namespace: $NS, labels: {app: romm-restore-drill}}
spec:
  restartPolicy: Never
  securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: fetch
      image: busybox:1.37
      command: [sleep, "900"]
      securityContext: {allowPrivilegeEscalation: false, readOnlyRootFilesystem: true, capabilities: {drop: [ALL]}}
      volumeMounts: [{name: gaming, mountPath: /backup, subPath: romm, readOnly: true}]
  volumes:
    - name: gaming
      persistentVolumeClaim: {claimName: romm-gaming, readOnly: true}
YAML
kubectl -n $NS wait --for=condition=Ready "pod/$ID-fetch" --timeout=180s >/dev/null || fail "the fetch pod did not start (NFS mount?)"
if [[ -z $WANT ]]; then
  WANT=$(kubectl -n $NS exec "$ID-fetch" -- sh -c 'ls -1 /backup/db-backups/ 2>/dev/null | grep -E "^romm-.*\.sql\.sops$" | sort | tail -1')
fi
[[ -n $WANT ]] || fail "no dump in Gaming/romm/db-backups/"
read -r mtime size < <(kubectl -n $NS exec "$ID-fetch" -- stat -c '%Y %s' "/backup/db-backups/$WANT") || fail "no file $WANT"
# In 1 MiB pieces, each as base64 text, each retried: one long kubectl exec stream breaks partway
# (websocket close 1006 after a few MB, 2026-12-12), raw or base64.
: > "$tmp/dump.sops"
chunks=$(( (size + 1048575) / 1048576 ))
for ((i = 0; i < chunks; i++)); do
  want_len=$(( i == chunks - 1 ? size - i * 1048576 : 1048576 ))
  for try in 1 2 3; do
    if kubectl -n $NS exec "$ID-fetch" -- sh -c "dd if='/backup/db-backups/$WANT' bs=1048576 skip=$i count=1 2>/dev/null | base64" 2>/dev/null \
        | base64 -d > "$tmp/chunk" 2>/dev/null && [[ $(wc -c < "$tmp/chunk" | tr -d ' ') == "$want_len" ]]; then
      cat "$tmp/chunk" >> "$tmp/dump.sops"; break
    fi
    ((try == 3)) && fail "piece $((i + 1)) of $chunks did not copy in 3 tries"
  done
done
[[ $(wc -c < "$tmp/dump.sops" | tr -d ' ') == "$size" ]] || fail "copied $(wc -c < "$tmp/dump.sops" | tr -d ' ') of $size bytes"
echo "    $WANT, $(( ($(date +%s) - mtime) / 3600 )) h old, $size bytes"

echo ">>> 2. decrypt"
sops decrypt --input-type binary --output-type binary "$tmp/dump.sops" > "$tmp/romm.sql" || fail "sops could not decrypt it (age key?)"
grep -q "CREATE DATABASE" "$tmp/romm.sql" || fail "the decrypted file is not a database dump"
echo "    $(wc -c < "$tmp/romm.sql") bytes of SQL"
if [[ ${FETCH:-} == only ]]; then
  install -m 600 "$tmp/romm.sql" ./romm.sql
  echo "./romm.sql written (delete it when done). Restore steps: apps/kubernetes/talos/apps/romm/README.md"
  exit 0
fi

echo ">>> 3. load it into a scratch MariaDB ($IMG)"
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $ID-db, namespace: $NS, labels: {app: romm-restore-drill}}
spec:
  restartPolicy: Never
  securityContext: {runAsNonRoot: true, runAsUser: 999, runAsGroup: 999, fsGroup: 999, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: db
      image: $IMG
      env:
        - {name: MARIADB_ALLOW_EMPTY_ROOT_PASSWORD, value: "1"}   # no Service and default-deny ingress: reached only through kubectl exec
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      resources: {limits: {memory: 1Gi}}
      volumeMounts: [{name: data, mountPath: /var/lib/mysql}, {name: run, mountPath: /run/mysqld}]
  volumes:
    - {name: data, emptyDir: {}}
    - {name: run, emptyDir: {}}
YAML
kubectl -n $NS wait --for=condition=Ready "pod/$ID-db" --timeout=180s >/dev/null || fail "the scratch database did not start"
for _ in $(seq 60); do kubectl -n $NS exec "$ID-db" -- mariadb-admin -u root ping >/dev/null 2>&1 && break; sleep 3; done
start=$(date +%s)
kubectl -n $NS exec -i "$ID-db" -- mariadb -u root < "$tmp/romm.sql" || fail "the dump did not load"
echo "    loaded in $(( $(date +%s) - start )) s"

echo ">>> 4. compare with the live database"
q="SELECT CONCAT('SELECT ''', table_name, ''', COUNT(*) FROM romm.\`', table_name, '\`') FROM information_schema.tables WHERE table_schema='romm' AND table_type='BASE TABLE' ORDER BY table_name"
counts() {  # counts <pod-or-deploy> <client command>: "table<TAB>rows" per table (SQL on stdin, never in a command line)
  local sql; sql=$(kubectl -n $NS exec -i "$1" -- sh -c "$2 -N" <<<"$q;" | paste -sd'|' - | sed 's/|/ UNION ALL /g')   # "-": macOS paste needs the file named
  [[ -n $sql ]] || return 0
  kubectl -n $NS exec -i "$1" -- sh -c "$2 -N" <<<"$sql;"
}
live=$(counts deploy/romm-mariadb 'MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mariadb -u root')
rest=$(counts "$ID-db" 'mariadb -u root')
[[ -n $live ]] || fail "could not read the live database"
[[ -n $rest ]] || fail "the restored copy has no tables"
LC_ALL=C join -t $'\t' -a1 -a2 -e MISSING -o 0,1.2,2.2 <(LC_ALL=C sort <<<"$live") <(LC_ALL=C sort <<<"$rest") > "$tmp/cmp"
printf '%-34s %10s %10s\n' table live restored; awk -F'\t' '{printf "%-34s %10s %10s\n", $1, $2, $3}' "$tmp/cmp"
missing=$(awk -F'\t' '$2=="MISSING" || $3=="MISSING"' "$tmp/cmp" | cut -f1)
emptied=$(awk -F'\t' '$2!="MISSING" && $3!="MISSING" && $2>0 && $3==0' "$tmp/cmp" | cut -f1)
[[ -z $missing ]] || fail "tables in one copy only: $(tr '\n' ' ' <<<"$missing")"
[[ -z $emptied ]] || fail "tables with rows live but none restored: $(tr '\n' ' ' <<<"$emptied")"
echo "OK: $WANT restores; every table is there and every table with rows has rows. Differences in counts are what changed since the dump."
