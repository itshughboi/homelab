#!/usr/bin/env bash
# Moves one app's data from its Docker volumes on dock-prod into its volumes on Talos.
#
#   move-from-docker.sh <app>           show what would be copied (reads only)
#   move-from-docker.sh <app> --apply   stop the Docker containers, back the data up on dock-prod,
#                                       copy it into the cluster and compare both sides file by file
#   move-from-docker.sh <app> --db-only run only the database step again, after an --apply whose file
#                                       copies matched: the files are compared again, not copied again
#
# It is the middle step of a move (docs/9-talos/11-Apps.md, 11.7):
#   1. merge the app's "prepare" change: production hostname, certificate, an image at least as new
#      as Docker's, and the app parked (replicas 0 in its kustomization), so nothing writes to the
#      volumes and Argo CD doesn't start it again
#   2. this script
#   3. merge the app's "cutover" change: unparked, and the DNS record pointing at the cluster
#
# What it does not do: start the app (step 3 does), touch DNS, or remove anything on dock-prod.
# The Docker containers are stopped, not removed; their volumes stay. Back out before step 3 with
# the "docker start" line it prints.
# The files that are in the cluster's volumes now (the test install's) are deleted before the copy:
# it asks first. A volume listed as "emptied" holds only what the app rebuilds (a search index).
# Needs: kubectl pointed at the cluster (source talos/lab/env.sh), jq (for an app with a database)
# and "ssh dock-prod" working, with a user there that can run docker. DOCK_HOST overrides the SSH name.
set -euo pipefail
APP=${1:-}; MODE=${2:-}
DOCK=${DOCK_HOST:-dock-prod}
HELPER=move-from-docker
SCRATCH=move-from-docker-dump   # a volume the script makes for a database dump and removes again
IMG=busybox:1.36

# Per app: the Docker containers to stop; what to copy, as "source>claim" (source is a Docker volume
# name, an absolute folder on dock-prod, or @container:/path for whatever folder that container has
# mounted there; claim may be "claim:folder" to copy into a folder of it); and the claims to empty
# without copying. SQUASHED lists claims on an NFS share that maps every client to one user: files
# land there as that user, so their original owners are not restored.
# An app with a database server also has DB="kind|Docker container|Talos deployment|database":
# the database is not copied as files. It is dumped from the running Docker server and loaded into
# a temporary pod made from the Talos deployment's own pod template, which runs on that
# deployment's (emptied) volume. Kinds: mysql, mariadb, postgres.
# STAY_UP lists deployments of the app that hold no data and may keep running through the move.
# An app is added here once its move is prepared, not before.
DB=""; SQUASHED=""; STAY_UP=""
case $APP in
  searxng) CONTAINERS="searxng"; COPIES="searxng_searxng-config>searxng-config"; EMPTY="" ;;
  # FreshRSS changes image in the move (linuxserver's to its own): only its data folder is taken,
  # which linuxserver's image keeps at www/freshrss/data inside its /config.
  freshrss) CONTAINERS="freshrss"; COPIES="/home/hughboi/data/freshrss/config/www/freshrss/data>freshrss-config"; EMPTY="" ;;
  mealie) CONTAINERS="mealie"; COPIES="mealie_data>mealie-data"; EMPTY="" ;;
  fasten-health) CONTAINERS="fasten-health"; COPIES="/home/hughboi/data/fastenhealth/db>fasten-health-db /home/hughboi/data/fastenhealth/cache>fasten-health-cache"; EMPTY="" ;;
  # Karakeep (the folder is still called hoarder). Its search index is not copied: it is rebuilt from
  # the bookmarks (Admin settings, Background jobs, "Reindex all bookmarks").
  hoarder) CONTAINERS="hoarder hoarder-chrome hoarder-search"; COPIES="hoarder_data>hoarder-data"; EMPTY="hoarder-meilisearch" ;;
  # ezBookkeeping: its files are what the container has at /ezbookkeeping/storage (a folder beside
  # its compose file); the MySQL volume is emptied and the database comes over as a dump.
  ezbookkeeping) CONTAINERS="ezbookkeeping"; COPIES="@ezbookkeeping:/ezbookkeeping/storage>ezbookkeeping-storage"; EMPTY="ezbookkeeping-mysql"
                 DB="mysql|ezbookkeeping-mysql|ezbookkeeping-mysql|ezbookkeeping" ;;
  # Grimmory: books and the import folder go to TrueNAS (the grimmory-files claim, storage/truenas),
  # the app's own data and the database to Longhorn. Docker's MariaDB was linuxserver's image, the
  # Talos one is the project's: the database comes over as a dump, so the image does not matter.
  grimmory) CONTAINERS="grimmory"
            COPIES="/home/hughboi/data/grimmory/data>grimmory-data /home/hughboi/data/grimmory/books>grimmory-files:books /home/hughboi/data/grimmory/bookdrop>grimmory-files:bookdrop"
            EMPTY="grimmory-mariadb"; SQUASHED="grimmory-files"
            DB="mariadb|grimmory-db|grimmory-mariadb|grimmory" ;;
  # Paperless: documents go to TrueNAS (the paperless-files claim, storage/truenas), the search index
  # and the database to Longhorn. The Postgres claim is emptied so the server sets itself up with the
  # password in the Talos Secret (Docker's, copied with secret.sh from-docker); then the dump is
  # loaded. Its import folder is not copied (uploads come from the phone app) and the queue starts empty.
  paperless-ngx) CONTAINERS="paperless-webserver paperless-gotenberg paperless-tika paperless-broker"
                 COPIES="paperless-ngx_data>paperless-data paperless-ngx_media>paperless-files:media"
                 EMPTY="paperless-postgres paperless-redis"; SQUASHED="paperless-files"
                 STAY_UP="paperless-gotenberg paperless-tika"
                 DB="postgres|paperless-db|paperless-postgres|paperless" ;;
  ""|-h|--help) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
  *) echo "no move is defined for '$APP' (see the table at the top of $0)"; exit 2 ;;
esac
case $MODE in ""|--apply|--db-only) ;; *) echo "unknown argument: $MODE"; exit 2 ;; esac
DBONLY=""
if [[ $MODE == --db-only ]]; then
  [[ -n $DB ]] || { echo "$APP has no database step"; exit 2; }
  DBONLY=1; MODE=--apply
fi
NS=$APP

# ssh joins its arguments and the far shell splits them again: quote each one so it arrives whole.
dock() { ssh -o BatchMode=yes "$DOCK" "$(printf '%q ' "$@")"; }
# A checksum over every file's content and name: the same on both sides means the same data.
SUM='cd "$0" && find . -type f -print0 | sort -z | xargs -0 -r sha256sum | sha256sum | cut -d" " -f1'
COUNT='cd "$0" && echo "$(find . -type f | wc -l) files, $(du -sk . | cut -f1) KB"'

kubectl get --raw /readyz >/dev/null 2>&1 || { echo "no cluster: source talos/lab/env.sh first"; exit 1; }
dock true 2>/dev/null || { echo "ssh $DOCK doesn't work from here"; exit 1; }
kubectl get ns "$NS" >/dev/null 2>&1 || { echo "the cluster has no namespace $NS: merge the app's prepare change first"; exit 1; }

# "claim" or "claim:folder" -> the claim, and where its files are inside the helper pod
claim_of() { local t=${1##*>}; echo "${t%%:*}"; }
path_of() { local t=${1##*>}; if [[ $t == *:* ]]; then echo "/mnt/${t%%:*}/${t#*:}"; else echo "/mnt/$t"; fi; }

# @container:/path -> the folder on dock-prod that the container has mounted at /path
resolved=""
for c in $COPIES; do
  src=${c%%>*}; tgt=${c##*>}
  if [[ $src == @* ]]; then
    ctr=${src#@}; dest=${ctr#*:}; ctr=${ctr%%:*}
    src=$(dock docker inspect -f "{{range .Mounts}}{{if eq .Destination \"$dest\"}}{{.Source}}{{end}}{{end}}" "$ctr") || src=""
    [[ $src == /* ]] || { echo "container $ctr on $DOCK has nothing mounted at $dest: nothing was changed"; exit 1; }
  fi
  resolved+="$src>$tgt "
done
COPIES=$resolved

# Database commands, run inside the database's own container on either side (the password comes
# from that container's environment and is never shown). $0 is the database name.
if [[ -n $DB ]]; then
  IFS='|' read -r DBKIND DBCTR DBDEPLOY DBNAME <<<"$DB"
  DBPOD=move-from-docker-db
  case $DBKIND in
    mysql)
      DB_READY='MYSQL_PWD="$MYSQL_ROOT_PASSWORD" mysql -h127.0.0.1 -uroot -e "select 1" >/dev/null 2>&1'
      DB_DUMP='MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysqldump -uroot --single-transaction --routines --triggers --no-tablespaces --databases "$0"'
      DB_LOAD='MYSQL_PWD="$MYSQL_ROOT_PASSWORD" exec mysql -h127.0.0.1 -uroot'
      DB_COUNTS='export MYSQL_PWD="$MYSQL_ROOT_PASSWORD"; for t in $(mysql -h127.0.0.1 -uroot -N -e "SELECT table_name FROM information_schema.tables WHERE table_schema = \"$0\" AND table_type = \"BASE TABLE\" ORDER BY table_name"); do echo "$t $(mysql -h127.0.0.1 -uroot -N -e "SELECT COUNT(*) FROM \`$t\`" "$0")"; done'
      DB_END="Dump completed" ;;
    mariadb)
      # As the app's own user (MYSQL_USER, in both images' environment), which owns the database:
      # the nightly dump on dock-prod does the same. The dump holds the tables only, and is loaded
      # into the database the Talos server made at its first start.
      DB_READY='MYSQL_PWD="$MYSQL_PASSWORD" mariadb -h127.0.0.1 -u"$MYSQL_USER" -e "select 1" "$0" >/dev/null 2>&1'
      DB_DUMP='MYSQL_PWD="$MYSQL_PASSWORD" exec mariadb-dump -u"$MYSQL_USER" --single-transaction --routines --triggers --no-tablespaces "$0"'
      DB_LOAD='MYSQL_PWD="$MYSQL_PASSWORD" exec mariadb -h127.0.0.1 -u"$MYSQL_USER" "$0"'
      DB_COUNTS='export MYSQL_PWD="$MYSQL_PASSWORD"; for t in $(mariadb -h127.0.0.1 -u"$MYSQL_USER" -N -e "SELECT table_name FROM information_schema.tables WHERE table_schema = \"$0\" AND table_type = \"BASE TABLE\" ORDER BY table_name"); do echo "$t $(mariadb -h127.0.0.1 -u"$MYSQL_USER" -N -e "SELECT COUNT(*) FROM \`$t\`" "$0")"; done'
      DB_END="Dump completed" ;;
    postgres)
      # -h 127.0.0.1: the image's first-run setup server listens on its socket only
      DB_READY='pg_isready -q -h 127.0.0.1 -U "$POSTGRES_USER" -d "$0"'
      DB_DUMP='exec pg_dump -U "$POSTGRES_USER" -d "$0" --no-owner --no-acl'
      DB_LOAD='exec psql -q -v ON_ERROR_STOP=1 -U "$POSTGRES_USER" -d "$0" >/dev/null'
      DB_COUNTS='for t in $(psql -At -U "$POSTGRES_USER" -d "$0" -c "select tablename from pg_tables where schemaname = \$\$public\$\$ order by 1"); do echo "$t $(psql -At -U "$POSTGRES_USER" -d "$0" -c "select count(*) from public.\"$t\"")"; done'
      DB_END="PostgreSQL database dump complete" ;;
    *) echo "unknown database kind: $DBKIND"; exit 2 ;;
  esac
fi

# A folder that isn't there must stop everything: Docker would quietly make it, empty, and an empty
# copy "matches".
for c in $COPIES; do
  src=${c%%>*}
  if [[ $src == /* ]] && ! dock test -d "$src"; then echo "$DOCK has no folder $src: nothing was changed"; exit 1; fi
done

echo "== $APP on $DOCK (Docker)"
# shellcheck disable=SC2086,SC2046  # lists of names
dock docker ps -a --format '{{.Names}}: {{.Image}}, {{.Status}}' $(printf -- '--filter name=^%s$ ' $CONTAINERS)
for c in $COPIES; do
  src=${c%%>*}
  echo "  $src: $(dock docker run --rm -v "$src:/v:ro" "$IMG" sh -c "$COUNT" /v)"
done
[[ -z $DB ]] || dock docker ps -a --format '{{.Names}}: {{.Image}}, {{.Status}} (database: dumped, then stopped)' --filter "name=^$DBCTR\$"
echo "== $APP on Talos"
kubectl -n "$NS" get deploy,statefulset -o custom-columns='KIND:.kind,NAME:.metadata.name,WANTED:.spec.replicas,IMAGES:.spec.template.spec.containers[*].image' --no-headers
claims=$(for c in $COPIES $EMPTY; do claim_of "$c"; done | awk '!seen[$0]++')
for pvc in $claims; do
  kubectl -n "$NS" get pvc "$pvc" -o custom-columns='CLAIM:.metadata.name,STATUS:.status.phase,SIZE:.status.capacity.storage' --no-headers
done
running=""
for d in $(kubectl -n "$NS" get deploy,statefulset -o jsonpath='{range .items[?(@.spec.replicas>0)]}{.metadata.name} {end}'); do
  case " $STAY_UP " in *" $d "*) ;; *) running+="$d " ;; esac
done
if [[ -n $running ]]; then
  echo; echo "Not parked on Talos: $running"
  echo "Merge the app's prepare change (replicas 0 in its kustomization) and wait for Argo CD to stop it."
  [[ $MODE != --apply ]] || exit 1
fi
# The data has to fit with room to spare: a volume that fills up mid-copy leaves the app broken.
for c in $COPIES; do
  src=${c%%>*}; pvc=$(claim_of "$c")
  kb=$(dock docker run --rm -v "$src:/v:ro" "$IMG" sh -c 'du -sk "$0" | cut -f1' /v)
  cap=$(kubectl -n "$NS" get pvc "$pvc" -o jsonpath='{.status.capacity.storage}')
  case $cap in *Gi) cap_kb=$(( ${cap%Gi} * 1024 * 1024 )) ;; *Mi) cap_kb=$(( ${cap%Mi} * 1024 )) ;; *) cap_kb=0 ;; esac
  if (( cap_kb > 0 && kb * 10 > cap_kb * 7 )); then
    echo; echo "$src holds $(( kb / 1024 )) MB and $pvc is only $cap: over 70% full after the copy."
    echo "Make the claim bigger in the app's pvc.yaml first."
    [[ $MODE != --apply ]] || exit 1
  fi
done
if [[ $MODE != --apply ]]; then echo; echo "Nothing was changed. To move the data: $0 $APP --apply"; exit 0; fi

echo
if [[ -n $DBONLY ]]; then
  echo "Database step only. The files copied earlier are compared again (${COPIES//>/ -> }), not copied;"
  echo "$CONTAINERS on $DOCK stay stopped and these Talos volumes are emptied: $EMPTY."
else
  echo "This stops $CONTAINERS on $DOCK, backs their data up there, deletes what is in the Talos"
  echo "volumes of $APP now (${COPIES//>/ -> }${EMPTY:+; emptied: $EMPTY}) and copies the Docker data in."
fi
[[ -z $DB ]] || echo "The $DBKIND database $DBNAME is dumped from $DBCTR, loaded into the emptied Talos volume and compared table by table; then $DBCTR is stopped too."
printf 'Type yes: '
read -r answer
[[ $answer == yes ]] || { echo "Nothing was changed."; exit 1; }

# the parked workloads' pods are gone by now; with some left running on purpose there is nothing to wait for
[[ -n $STAY_UP ]] || kubectl -n "$NS" wait --for=delete pod --all --timeout=120s >/dev/null 2>&1 || true

echo "== stopping on $DOCK: $CONTAINERS"
# shellcheck disable=SC2086
dock docker stop $CONTAINERS >/dev/null
echo "   back out (before the cutover is merged): ssh $DOCK docker start ${DB:+$DBCTR }$CONTAINERS"

stamp=$(date +%Y%m%d-%H%M%S)
TOCOPY=$COPIES; [[ -z $DBONLY ]] || TOCOPY=""   # --db-only: nothing is backed up, emptied for a copy or copied again
echo "== backup on $DOCK: /home/hughboi/backups/$APP/"
[[ -z $DBONLY ]] || echo "   kept from the earlier run (only the database dump is new)"
for c in $TOCOPY; do
  src=${c%%>*}; name=${c##*>}; name=${name//:/-}
  dock docker run --rm -v "$src:/v:ro" -v "/home/hughboi/backups/$APP:/b" "$IMG" \
    sh -c 'tar -czf "/b/$1" -C /v . && ls -l "/b/$1" | sed "s/^/   /"' sh "pre-talos-$stamp-$name.tar.gz"
done

echo "== helper pod in $NS"
mounts=""; vols=""
for pvc in $claims; do
  mounts+="{\"name\":\"$pvc\",\"mountPath\":\"/mnt/$pvc\"},"
  vols+="{\"name\":\"$pvc\",\"persistentVolumeClaim\":{\"claimName\":\"$pvc\"}},"
done
said=$(mktemp)   # what a database command wrote to its error output: messages only, never data
cleanup() {
  rm -f "$said" "$said.read"
  kubectl -n "$NS" delete pod "$HELPER" "${DBPOD:-$HELPER}" --ignore-not-found --wait=false >/dev/null 2>&1 || true
  kubectl -n "$NS" delete pvc "$SCRATCH" --ignore-not-found --wait=false >/dev/null 2>&1 || true   # the script's own scratch volume
}
trap cleanup EXIT
kubectl -n "$NS" run "$HELPER" --image="$IMG" --restart=Never --overrides="{\"spec\":{\"enableServiceLinks\":false,\"containers\":[{\"name\":\"$HELPER\",\"image\":\"$IMG\",\"command\":[\"sleep\",\"7200\"],\"volumeMounts\":[${mounts%,}]}],\"volumes\":[${vols%,}]}}" >/dev/null
kubectl -n "$NS" wait --for=condition=Ready "pod/$HELPER" --timeout=300s >/dev/null
pod() { kubectl -n "$NS" exec -i "$HELPER" -- "$@"; }

# Emptied: each claim listed in EMPTY, and each place a copy goes to (for "claim:folder" only that
# folder, made if it isn't there: the rest of the claim is left alone).
for c in $TOCOPY $EMPTY; do
  pod sh -c 'mkdir -p "$0" && cd "$0" && find . -mindepth 1 -maxdepth 1 -exec rm -rf {} +' "$(path_of "$c")"
done
bad=0
for c in $COPIES; do
  src=${c%%>*}; pvc=$(claim_of "$c"); dst=$(path_of "$c")
  if [[ -n $DBONLY ]]; then echo "== comparing $src with ${c##*>}"; else echo "== copying $src -> ${c##*>}"; fi
  owner=""; case " $SQUASHED " in *" $pvc "*) owner="-o" ;; esac   # -o: don't restore owners (the share maps everyone to one user)
  # shellcheck disable=SC2086  # $owner is one flag or nothing
  [[ -n $DBONLY ]] || dock docker run --rm -v "$src:/v:ro" "$IMG" tar -C /v -cf - . | pod tar -C "$dst" $owner -xf -
  a=$(dock docker run --rm -v "$src:/v:ro" "$IMG" sh -c "$SUM" /v)
  b=$(pod sh -c "$SUM" "$dst")
  echo "   Docker: $(dock docker run --rm -v "$src:/v:ro" "$IMG" sh -c "$COUNT" /v)"
  echo "   Talos:  $(pod sh -c "$COUNT" "$dst")"
  if [[ -n $a && $a == "$b" ]]; then echo "   identical (checksum over every file)"; else echo "   DIFFERENT: $a (Docker) vs $b (Talos)"; bad=1; fi
done
if ((bad)); then
  echo; echo "The copy does not match. Don't merge the cutover. Start Docker again: ssh $DOCK docker start ${DB:+$DBCTR }$CONTAINERS"
  exit 1
fi

if [[ -n $DB ]]; then
  echo "== database $DBNAME ($DBKIND)"
  kubectl -n "$NS" delete pod "$HELPER" --ignore-not-found --wait=true >/dev/null   # it holds the database's volume
  dock docker start "$DBCTR" >/dev/null                                            # an earlier run may have stopped it
  n=0; until dock docker exec "$DBCTR" sh -c "$DB_READY" "$DBNAME" 2>/dev/null; do ((++n < 60)) || { echo "   $DBCTR on $DOCK doesn't answer"; exit 1; }; sleep 2; done
  dumpfile="pre-talos-$stamp-$DBNAME.sql.gz"
  # sh has no pipefail: a dump that died leaves a short file, so its last line is checked instead
  dock sh -c 'docker exec "$0" sh -c "$1" "$2" | docker run --rm -i -v "$3:/b" "$4" sh -c "gzip > /b/$5"' \
    "$DBCTR" "$DB_DUMP" "$DBNAME" "/home/hughboi/backups/$APP" "$IMG" "$dumpfile"
  # Its closing comment is within the last few lines, not always the very last: pg_dump follows it
  # with an \\unrestrict line since the 2025 security releases.
  dumpend=$(dock docker run --rm -v "/home/hughboi/backups/$APP:/b:ro" "$IMG" sh -c 'gunzip -c "/b/$0" | tail -n 12' "$dumpfile") || dumpend=""
  grep -q "$DB_END" <<<"$dumpend" ||
    { echo "   the dump on $DOCK is incomplete (/home/hughboi/backups/$APP/$dumpfile): nothing was loaded. It ends:"; grep . <<<"$dumpend" | tail -n 4 | cut -c1-120 | sed 's/^/     /'; exit 1; }
  echo "   dumped: /home/hughboi/backups/$APP/$dumpfile on $DOCK"
  # one connection per table: a warning the server gives on connecting would repeat for each, so it is shown once
  a=$(dock docker exec "$DBCTR" sh -c "$DB_COUNTS" "$DBNAME" 2>"$said")
  [[ ! -s $said ]] || { echo "   $DBCTR said, for each table:"; awk '!seen[$0]++' "$said" | cut -c1-200 | sed 's/^/     /'; }

  # The dump reaches the database pod on a scratch volume, not through "kubectl exec -i" into that pod:
  # input sent that way arrived cut short or not at all here, with no error from either end (the fault
  # is described in kubernetes/kubernetes issue 112834). The helper pod writes it to the volume the way
  # the app's files were copied, the checksum is compared, and the database pod mounts the volume.
  dumpdir="/home/hughboi/backups/$APP"
  dumpsize=$(dock sh -c 'wc -c < "$0"' "$dumpdir/$dumpfile")
  [[ $dumpsize =~ ^[0-9]+$ ]] || { echo "   can't read the size of $dumpdir/$dumpfile on $DOCK"; exit 1; }
  want=$(dock sha256sum "$dumpdir/$dumpfile" | cut -d' ' -f1)
  dbclaim=$(kubectl -n "$NS" get deploy "$DBDEPLOY" -o json | jq -r '[.spec.template.spec.volumes[]?.persistentVolumeClaim.claimName | select(. != null)][0] // ""')
  [[ -n $dbclaim ]] || { echo "   deployment $DBDEPLOY has no volume claim to take the storage class from"; exit 1; }
  class=$(kubectl -n "$NS" get pvc "$dbclaim" -o jsonpath='{.spec.storageClassName}')
  printf '%s\n' "apiVersion: v1" "kind: PersistentVolumeClaim" "metadata: {name: $SCRATCH, namespace: $NS}" "spec:" \
    "  accessModes: [ReadWriteOnce]" "  storageClassName: \"$class\"" "  resources: {requests: {storage: $(( dumpsize / 1073741824 * 2 + 1 ))Gi}}" |
    kubectl apply -f - >/dev/null
  kubectl -n "$NS" run "$HELPER" --image="$IMG" --restart=Never --overrides="{\"spec\":{\"enableServiceLinks\":false,\"containers\":[{\"name\":\"$HELPER\",\"image\":\"$IMG\",\"command\":[\"sleep\",\"7200\"],\"volumeMounts\":[{\"name\":\"dump\",\"mountPath\":\"/mnt/dump\"}]}],\"volumes\":[{\"name\":\"dump\",\"persistentVolumeClaim\":{\"claimName\":\"$SCRATCH\"}}]}}" >/dev/null 2>&1
  kubectl -n "$NS" wait --for=condition=Ready "pod/$HELPER" --timeout=300s >/dev/null
  got=""; try=0; st=(0 0)
  while [[ $got != "$want" ]]; do
    if ((++try > 3)); then
      echo "   the dump did not arrive whole on the scratch volume in 3 tries. Last try: sending from $DOCK exit ${st[0]}, receiving in the pod exit ${st[1]}"
      echo "   on $DOCK: $dumpsize bytes; in the pod: $(pod sh -c 'wc -c < "/mnt/dump/$0"' "$dumpfile" 2>/dev/null || echo "?") bytes"
      echo "   sending said:"; tail -n 8 "$said.read" | cut -c1-300 | sed 's/^/     /'
      echo "   receiving said:"; tail -n 8 "$said" | cut -c1-300 | sed 's/^/     /'
      echo "   Docker's database is still running and untouched. The files on Talos are complete: after the fix, run $0 $APP --db-only"
      exit 1
    fi
    ((try == 1)) || echo "   the dump arrived short (try $((try - 1))): sending it again"
    set +e
    dock tar -C "$dumpdir" -cf - "$dumpfile" 2>"$said.read" | pod tar -C /mnt/dump -xf - 2>"$said"
    st=("${PIPESTATUS[@]}")
    set -e
    got=$(pod sh -c 'sha256sum "/mnt/dump/$0" | cut -d" " -f1' "$dumpfile" 2>>"$said") || got=""
    [[ -n $want ]] || got="-"   # no checksum from dock-prod: never a match
  done
  echo "   the dump is on a scratch volume in the cluster (same checksum as on $DOCK)"
  kubectl -n "$NS" delete pod "$HELPER" --wait=true >/dev/null   # the volume goes to the database pod

  # A pod with the deployment's own pod template (image, user, environment, volume), under another
  # name and without its labels, so the Service doesn't send the app to it and Argo CD ignores it.
  # It also gets the scratch volume, read-only, at /move-dump.
  kubectl -n "$NS" get deploy "$DBDEPLOY" -o json |
    jq --arg n "$DBPOD" --arg c "$SCRATCH" '{apiVersion: "v1", kind: "Pod", metadata: {name: $n, namespace: .metadata.namespace},
      spec: (.spec.template.spec + {restartPolicy: "Never"}
        | .volumes += [{name: "move-dump", persistentVolumeClaim: {claimName: $c}}]
        | .containers[0].volumeMounts += [{name: "move-dump", mountPath: "/move-dump", readOnly: true}])}' |
    kubectl apply -f - >/dev/null
  kubectl -n "$NS" wait --for=condition=Ready "pod/$DBPOD" --timeout=300s >/dev/null
  dbpod() { kubectl -n "$NS" exec "$DBPOD" -- "$@"; }   # no -i: none of these commands reads input
  # Ready can be the image's first-run setup server; wait for the real one, which answers on TCP
  # (2>/dev/null: kubectl prints "exit code 1" for every "not yet")
  n=0; until dbpod sh -c "$DB_READY" "$DBNAME" 2>/dev/null; do ((++n < 100)) || { echo "   the database pod on Talos doesn't answer"; exit 1; }; sleep 3; done
  echo "   loading into Talos"
  set +e
  dbpod sh -c "gunzip -t \"/move-dump/\$1\" && gunzip -c \"/move-dump/\$1\" | { $DB_LOAD; }" "$DBNAME" "$dumpfile" 2>"$said"
  rc=$?
  set -e
  if ((rc)); then
    echo "   the load failed in the pod (exit $rc). It said:"; tail -n 15 "$said" | cut -c1-300 | sed 's/^/     /'
    echo "   the database server's last lines:"
    kubectl -n "$NS" logs "$DBPOD" --tail=15 2>&1 | cut -c1-300 | sed 's/^/     /'
    b=$(dbpod sh -c "$DB_COUNTS" "$DBNAME" 2>/dev/null) || b=""
    echo "   how far it got: $(grep -c . <<<"$b" || true) of $(grep -c . <<<"$a" || true) tables exist on Talos, with $(awk '{s += $2} END {print s + 0}' <<<"$b") of $(awk '{s += $2} END {print s + 0}' <<<"$a") rows"
    echo "   Docker's database is still running and untouched. The files on Talos are complete: after the fix, run $0 $APP --db-only"
    exit 1
  fi
  [[ ! -s $said ]] || { echo "   the client said while loading:"; awk '!seen[$0]++' "$said" | head -n 10 | cut -c1-200 | sed 's/^/     /'; }
  b=$(dbpod sh -c "$DB_COUNTS" "$DBNAME" 2>"$said")
  [[ ! -s $said ]] || { echo "   the Talos database said, for each table:"; awk '!seen[$0]++' "$said" | cut -c1-200 | sed 's/^/     /'; }
  tables=$(grep -c . <<<"$a" || true); rows=$(awk '{s += $2} END {print s + 0}' <<<"$a")
  if [[ -n $a && $a == "$b" ]]; then echo "   identical: $tables tables, $rows rows, the same count in every table"
  else echo "   DIFFERENT row counts (table, Docker, Talos):"; join -a1 -a2 -e - -o 0,1.2,2.2 <(sort <<<"$a") <(sort <<<"$b") | awk '$2 != $3' | sed 's/^/     /'; bad=1; fi
  kubectl -n "$NS" delete pod "$DBPOD" --wait=true >/dev/null      # a clean shutdown, before the deployment gets the volume
  if ((bad)); then
    echo; echo "The database does not match. Don't merge the cutover. Docker's is still running; start the app again: ssh $DOCK docker start $CONTAINERS"
    exit 1
  fi
  dock docker stop "$DBCTR" >/dev/null
fi
echo
echo "Done: the data of $APP is on Talos and matches Docker. The app is still parked."
echo "Next: merge the app's cutover change (unparks it and moves the DNS record)."
