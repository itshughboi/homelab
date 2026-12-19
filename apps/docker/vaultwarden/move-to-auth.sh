#!/usr/bin/env bash
# Moves Vaultwarden from dock-prod to the auth VM in one run: every step of MANUAL.md
# "Move to the auth VM", checked as it goes, and put back on dock-prod if a step fails before
# the switch. Run from the Mac on main, after auth-vaultwarden-prep is merged and with the PR of
# auth-move-vaultwarden open (this script merges it at the right moment, after asking).
#
#   apps/docker/vaultwarden/move-to-auth.sh
#
# Data and the age key go dock-prod -> Athena -> auth VM, never through the Mac. Asks for: the
# Semaphore API token (once), your sudo password on dock-prod only if sudo there asks (it usually does not), and "yes" before
# Vaultwarden stops and before the merge. Vaultwarden is down for a few minutes. The dock-prod
# copy is stopped, never deleted.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
AUTH=10.10.10.16
# shellcheck disable=SC2088  # expanded on Athena, where the key lives
KEY='~/.ssh/homelab-athena_id_ed25519'
DATA=/home/hughboi/data/vaultwarden
BRANCH=auth-move-vaultwarden
step() { printf '\n== %s\n' "$*"; }
die() { echo "!!! $*" >&2; exit 1; }
on_auth() { ssh athena "ssh -o BatchMode=yes -i $KEY hughboi@$AUTH $(printf '%q' "$1")"; }
on_dock() { ssh athena "ssh -o BatchMode=yes dock-prod $(printf '%q' "$1")"; }

step "Preflight"
[[ $(git branch --show-current) == main ]] || die "run it on main (git switch main && git pull)"
grep -q '8222:80' apps/docker/vaultwarden/compose.yaml || die "auth-vaultwarden-prep isn't on this main yet: git pull"
on_dock 'docker inspect -f "{{.State.Running}}" vaultwarden' | grep -q true || die "Vaultwarden isn't running on dock-prod: nothing to move, or it was moved already"
on_auth "test ! -e $DATA/data/db.sqlite3" || die "the auth VM already has $DATA/data/db.sqlite3: moved already? Not touching it"
# shellcheck source=scripts/gitea-lib.sh
. scripts/gitea-lib.sh
PR=$(api GET "/pulls?state=open&limit=50" | jq -r --arg b "$BRANCH" '.[] | select(.head.ref == $b) | .number' | head -1)
[[ -n $PR ]] || die "no open PR for $BRANCH: push it and open the PR first (don't merge it)"
echo "dock-prod: Vaultwarden running. auth VM: no data yet. PR #$PR ($BRANCH) open."
[[ -n ${SEMAPHORE_API_TOKEN:-} ]] || { printf 'Semaphore API token: ' >&2; read -rs SEMAPHORE_API_TOKEN; echo >&2; }
export SEMAPHORE_API_TOKEN
trap 'unset TOK SEMAPHORE_API_TOKEN' EXIT

step "1. A fresh backup on dock-prod (Semaphore vaultwarden-backup)"
scripts/semaphore-run.sh vaultwarden-backup

read -rp $'\nVaultwarden goes down now until the switch (a few minutes). Type yes to go on: ' ok
[[ $ok == yes ]] || die "stopped before changing anything"

STOPPED=0
rollback() {
  ((STOPPED)) || return 0
  echo "!!! a step failed: starting Vaultwarden and its backup timer on dock-prod again" >&2
  ssh -t athena 'ssh -t dock-prod "docker start vaultwarden && sudo systemctl enable --now vaultwarden-backup.timer"' || true
  echo "dock-prod is serving again (the route never changed). What reached the auth VM is left there; the PR is not merged." >&2
}
trap 'rollback' ERR

step "2. Stop the backups and Vaultwarden on dock-prod"
ssh -t athena 'ssh -t dock-prod "sudo systemctl disable --now vaultwarden-backup.timer && docker stop vaultwarden"'
STOPPED=1

step "3. Copy data and archives, dock-prod -> auth VM (owners kept)"
ssh athena "ssh dock-prod 'docker run --rm -v $DATA:/d:ro alpine tar -C /d -cf - data backups' | ssh -o BatchMode=yes -i $KEY hughboi@$AUTH 'docker run --rm -i -v $DATA:/d alpine tar -C /d -xpf -'"

step "4. The age key the backups test-restore with (never printed, owner only)"
ssh athena "ssh dock-prod 'cat ~/.config/age/keys.txt' | ssh -o BatchMode=yes -i $KEY hughboi@$AUTH 'install -d -m 700 ~/.config/age && umask 077 && cat > ~/.config/age/keys.txt'"

step "5. Check: the same database on both sides, the key in place"
src=$(on_dock "sha256sum $DATA/data/db.sqlite3 | cut -d' ' -f1")
dst=$(on_auth "sha256sum $DATA/data/db.sqlite3 | cut -d' ' -f1")
[[ -n $src && $src == "$dst" ]] || { echo "database differs: dock-prod $src, auth $dst"; false; }
on_auth 'test "$(stat -c %a ~/.config/age/keys.txt)" = 600 && test -s ~/.config/age/keys.txt' || { echo "age key missing or not 600 on the auth VM"; false; }
echo "db.sqlite3 identical ($src), age key in place"

step "6. Start it on the auth VM (Semaphore sops-deploy, Limit auth)"
scripts/semaphore-run.sh sops-deploy --limit auth service=vaultwarden
for _ in $(seq 1 30); do on_auth 'curl -fsS -m 3 http://localhost:8222/alive >/dev/null' && break; sleep 2; done
on_auth 'curl -fsS -m 3 http://localhost:8222/alive >/dev/null' || { echo "Vaultwarden doesn't answer on the auth VM"; false; }
echo "the auth VM's Vaultwarden answers"

step "7. Switch the route: merge PR #$PR ($BRANCH)"
read -rp "Merge PR #$PR now? Type yes: " ok
[[ $ok == yes ]] || { echo "not merged: Vaultwarden stays down until it is"; false; }
api POST "/pulls/$PR/merge" '{"Do":"merge"}' >/dev/null || { echo "the merge failed (CI not green yet?). Merge it in Gitea, the rest goes on by itself"; }
trap - ERR
STOPPED=0
echo "waiting for the edge to route vaultwarden.hughboi.cc to the auth VM (up to 10 minutes)..."
for _ in $(seq 1 60); do
  code=$(curl -s -o /dev/null -w '%{http_code}' -m 5 https://vaultwarden.hughboi.cc/alive || true)
  [[ $code == 200 ]] && break   # dock-prod's copy is stopped: a 200 can only come from the auth VM
  sleep 10
done
[[ ${code:-} == 200 ]] || die "vaultwarden.hughboi.cc doesn't answer 200 yet: check the merge and the edge (the auth VM's copy is running)"
echo "https://vaultwarden.hughboi.cc is served by the auth VM"

step "8. Backups from the auth VM now (Semaphore vaultwarden-backup: installs the timer, makes and test-restores one)"
scripts/semaphore-run.sh vaultwarden-backup
step "Done. Sign in on the web vault and in one app to check. Going back: MANUAL.md, end of the move."
