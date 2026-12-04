#!/usr/bin/env bash
# learn-db.sh: a throwaway copy of a homelab database on the Mac, to learn SQL on data I know
# (with DBeaver or any client). Restored from last night's backup dump, never the live database:
# nothing done here can touch a running app.
#
#   scripts/learn-db.sh list               the databases it knows, and which are running
#   scripts/learn-db.sh <name>             fetch the latest dump, start the database, restore, print
#                                          the DBeaver settings (again: replaces the copy with a fresh one)
#   scripts/learn-db.sh stop <name>        remove the container and the local dump
#
# name      engine        dump (all on dock-prod)                                  local port
# gitea     Postgres 16   backups/athena/<stamp>-gitea.pgdump.age (age-encrypted)     15434
# paperless Postgres 15   backups/dumps/<stamp>/paperless.pgdump                      15432
# immich    Postgres 14   backups/dumps/<stamp>/immich-home.pgdump (Immich's image)   15433
# romm      MariaDB 11.8  backups/dumps/<stamp>/romm.sql.gz                           13306
# semaphore MySQL 8.4     backups/athena/<stamp>-semaphore.sql.gz.age                 13307
#
# Left out on purpose: Vaultwarden and Pocket ID (secrets), UniFi (MongoDB, not SQL).
# The copies listen on 127.0.0.1 only; user "learn", password "learn". They hold real data
# (names, e-mail addresses, password hashes): stop them when done; the dumps are in
# ~/learn-db/<name>, mode 700, and removed by stop.
# Needs: Docker (Docker Desktop) running, SSH to dock-prod with the Mac key; for gitea and
# semaphore an age identity that can read the Athena dumps (AGE_IDENTITY=path, else the usual
# SOPS key files; without one it decrypts on Athena and streams the result over SSH).
set -euo pipefail
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
DOCKPROD=hughboi@10.10.10.10; ATHENA=hughboi@10.10.10.8
ROOT=$HOME/learn-db
ssh_() { ssh -i "$KEY" -o BatchMode=yes -o ConnectTimeout=8 "$@"; }

# name: engine image port remote-path-pattern
spec() {
  case $1 in
    gitea)     echo "pg postgres:16-alpine 15434 athena:*-gitea.pgdump.age" ;;
    paperless) echo "pg postgres:15 15432 dumps:paperless.pgdump" ;;
    immich)    echo "pg ghcr.io/immich-app/postgres:14-vectorchord0.4.3-pgvector0.8.0-pgvectors0.3.0 15433 dumps:immich-home.pgdump" ;;
    romm)      echo "my mariadb:11.8 13306 dumps:romm.sql.gz" ;;
    semaphore) echo "my mysql:8.4 13307 athena:*-semaphore.sql.gz.age" ;;
    *) return 1 ;;
  esac
}
NAMES="gitea paperless immich romm semaphore"

case ${1:-} in
  ""|-h|--help) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
  list)
    for n in $NAMES; do
      read -r eng img port src <<<"$(spec "$n")"
      st=$(docker ps --filter "name=^learn-$n$" --format '{{.Status}}' 2>/dev/null)
      printf '%-10s %-9s 127.0.0.1:%-6s %s\n' "$n" "$([[ $eng == pg ]] && echo Postgres || echo MySQL)" "$port" "${st:-not running}"
    done; exit 0 ;;
  stop)
    n=${2:?stop needs a name}; spec "$n" >/dev/null || { echo "unknown: $n (scripts/learn-db.sh list)"; exit 2; }
    docker rm -f "learn-$n" >/dev/null 2>&1 && echo "removed container learn-$n" || echo "no container learn-$n"
    rm -rf "${ROOT:?}/$n" && echo "removed $ROOT/$n"; exit 0 ;;
esac

n=$1; spec "$n" >/dev/null || { echo "unknown: $n (scripts/learn-db.sh list)"; exit 2; }
read -r eng img port src <<<"$(spec "$n")"
docker info >/dev/null 2>&1 || { echo "Docker is not running: start Docker Desktop"; exit 1; }
mkdir -p "$ROOT/$n"; chmod 700 "$ROOT" "$ROOT/$n"
where=${src%%:*}; pat=${src#*:}

# 1. Fetch the newest dump from dock-prod (the nightly dumps are root's: read them with sudo -n)
if [[ $where == dumps ]]; then
  dir=$(ssh_ "$DOCKPROD" 'sudo -n ls -1 /home/hughboi/backups/dumps | tail -1')
  remote=/home/hughboi/backups/dumps/$dir/$pat
  echo "fetching $remote"
  ssh_ "$DOCKPROD" "sudo -n cat '$remote'" > "$ROOT/$n/dump"
else
  remote=$(ssh_ "$DOCKPROD" "sudo -n sh -c 'ls -1 /home/hughboi/backups/athena/$pat | tail -1'")
  echo "fetching $remote (age-encrypted)"
  ident=${AGE_IDENTITY:-}
  for f in "$HOME/.config/sops/age/keys.txt" "$HOME/Library/Application Support/sops/age/keys.txt"; do
    [[ -z $ident && -r $f ]] && ident=$f
  done
  if [[ -n $ident ]] && command -v age >/dev/null; then
    ssh_ "$DOCKPROD" "sudo -n cat '$remote'" | age -d -i "$ident" > "$ROOT/$n/dump"
  else
    echo "no age identity here: decrypting on Athena (its homelab key), streamed over SSH"
    ssh_ "$DOCKPROD" "sudo -n cat '$remote'" | ssh_ "$ATHENA" 'age -d -i "${SOPS_AGE_KEY_FILE:-$HOME/.config/sops/age/keys.txt}"' > "$ROOT/$n/dump"
  fi
fi
chmod 600 "$ROOT/$n/dump"
[[ -s $ROOT/$n/dump ]] || { echo "the dump came back empty"; exit 1; }
echo "dump: $(du -h "$ROOT/$n/dump" | cut -f1)"

# 2. A fresh database, on 127.0.0.1 only
docker rm -f "learn-$n" >/dev/null 2>&1 || true
if [[ $eng == pg ]]; then
  docker run -d --name "learn-$n" -p "127.0.0.1:$port:5432" \
    -e POSTGRES_USER=learn -e POSTGRES_PASSWORD=learn -e POSTGRES_DB="$n" "$img" >/dev/null
  until docker exec "learn-$n" psql -h 127.0.0.1 -U learn -d "$n" -c 'select 1' >/dev/null 2>&1; do sleep 1; done
  echo "restoring (warnings about roles and owners are expected: --no-owner)"
  docker exec -i "learn-$n" pg_restore -U learn -d "$n" --no-owner --no-privileges < "$ROOT/$n/dump" 2>"$ROOT/$n/restore.log" || true
  tables=$(docker exec "learn-$n" psql -U learn -d "$n" -tAc "select count(*) from information_schema.tables where table_schema not in ('pg_catalog','information_schema')")
else
  cli=mysql; pre=MYSQL; [[ $img == mariadb* ]] && { cli=mariadb; pre=MARIADB; }
  docker run -d --name "learn-$n" -p "127.0.0.1:$port:3306" \
    -e ${pre}_ROOT_PASSWORD=learn -e ${pre}_DATABASE="$n" -e ${pre}_USER=learn -e ${pre}_PASSWORD=learn "$img" >/dev/null
  until docker exec "learn-$n" $cli -h127.0.0.1 -uroot -plearn -e 'select 1' >/dev/null 2>&1; do sleep 2; done
  echo "restoring"
  gzip -dc "$ROOT/$n/dump" | docker exec -i "learn-$n" $cli -uroot -plearn "$n" 2>"$ROOT/$n/restore.log" || true
  tables=$(docker exec "learn-$n" $cli -uroot -plearn -N -e "select count(*) from information_schema.tables where table_schema='$n'" 2>/dev/null)
fi

# 3. What to put in DBeaver
cat <<INFO

learn-$n is running with $tables tables (restore messages: $ROOT/$n/restore.log)

DBeaver: New Database Connection -> $([[ $eng == pg ]] && echo PostgreSQL || ([[ $img == mariadb* ]] && echo MariaDB || echo MySQL))
  Host      127.0.0.1
  Port      $port
  Database  $n
  User      learn
  Password  learn
$([[ $eng == pg ]] && echo "  (PostgreSQL: on the PostgreSQL tab, tick \"Show all databases\" if the tree looks empty)" || echo "  (MySQL 8: Driver properties -> allowPublicKeyRetrieval = true)")

When done:  scripts/learn-db.sh stop $n
INFO
