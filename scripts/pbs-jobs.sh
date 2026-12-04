#!/usr/bin/env bash
# What PBS does by itself on a schedule, as a file in git: proxmox/pbs-jobs.json.
#   prune    how long backups are kept (PBS prunes because the logins Proxmox backs up with are
#            not allowed to delete anything: ansible/playbooks/proxmox/pbs-storage)
#   verify   re-reads backups and checks every chunk, so a rotten backup is found before a restore
#   gc       garbage collection: the time of day a datastore really frees what pruning marked
#
#   scripts/pbs-jobs.sh            show how the file differs from what is live (reads only)
#   scripts/pbs-jobs.sh --apply    the same, then make PBS match the file
#   scripts/pbs-jobs.sh export     overwrite the file with what is live for its datastores
#
# The file, as PBS names things (proxmox-backup-manager prune-job list / verify-job list):
#   { "prune":  [ { "id": "keep-talos", "store": "zfs-backups", "ns": "talos", "schedule": "08:30",
#                   "keep-daily": 7, "keep-weekly": 4, "comment": "..." } ],
#     "verify": [ { "id": "verify-zfs-backups", "store": "zfs-backups", "schedule": "daily",
#                   "ignore-verified": true, "outdated-after": 30 } ],
#     "gc":     { "zfs-backups": "09:00" } }
# "ns" is the namespace (left out = the top level of the datastore). A job also covers the
# namespaces below its own unless "max-depth": 0 says to stay where it is.
# The file is the whole truth for every datastore it names: with --apply a live prune or verify
# job on such a datastore that is not in the file is REMOVED (the diff shows it first), and a job
# that differs is removed and created again. Datastores the file does not name are not touched.
#
# Talks to PBS over SSH as root, so no API token is stored. --apply refuses on a branch that does
# not contain the latest main; --apply --old-branch-ok skips that. Exit 1 when the file and PBS
# differ and nothing was applied.
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...). Needs jq.
# On merge it runs ON PBS instead (ansible/playbooks/proxmox/jobs-apply): LOCAL=1 runs
# proxmox-backup-manager right there instead of over SSH, and the branch check is skipped.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=proxmox/pbs-jobs.json
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
PBS=${PBS_SSH:-root@10.10.10.6}
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export ]] || { sed -n '2,30p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
jq -e '(.prune | type == "array") and (.verify | type == "array") and (.gc | type == "object")
  and ([.prune[], .verify[] | (.id | type == "string") and (.store | type == "string") and (.schedule | type == "string")] | all)' "$FILE" >/dev/null 2>&1 \
  || { echo "$FILE has the wrong shape: prune and verify are lists of jobs (each with id, store, schedule), gc maps a datastore to a time"; exit 4; }
if [[ $cmd == --apply && ${2:-} != --old-branch-ok && ${LOCAL:-} != 1 ]]; then
  git fetch -q origin main 2>/dev/null || { echo "NOT APPLIED: could not fetch origin/main to check that this branch is current. Fix the connection to Gitea, or add --old-branch-ok to skip the check."; exit 6; }
  if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "NOT APPLIED: branch $(git rev-parse --abbrev-ref HEAD) does not contain the latest main, so its $FILE may be an old one."
    echo "Switch to main (git switch main && git pull) or merge main into this branch, then run again. To apply anyway: --apply --old-branch-ok"
    exit 6
  fi
fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
if [[ ${LOCAL:-} == 1 ]]; then on() { bash -c "$1" < /dev/null; }
else on() { ssh -o BatchMode=yes -o ConnectTimeout=8 -i "$KEY" "$PBS" "$1" < /dev/null; }; fi
# One shape for both sides: the fields we manage, jobs sorted by id, keys sorted. A switch that
# is off (false) is the same as one that is not there.
CLEAN='with_entries(select(.value != null and .value != "" and .value != false))'
PRUNE="[.[] | {id, store, ns, \"max-depth\": .\"max-depth\", schedule, \"keep-last\": .\"keep-last\", \"keep-hourly\": .\"keep-hourly\", \"keep-daily\": .\"keep-daily\", \"keep-weekly\": .\"keep-weekly\", \"keep-monthly\": .\"keep-monthly\", \"keep-yearly\": .\"keep-yearly\", comment, disable} | $CLEAN] | sort_by(.id)"
VERIFY="[.[] | {id, store, ns, \"max-depth\": .\"max-depth\", schedule, \"ignore-verified\": .\"ignore-verified\", \"outdated-after\": .\"outdated-after\", comment, disable} | $CLEAN] | sort_by(.id)"
jq -S "{prune: (.prune | $PRUNE), verify: (.verify | $VERIFY), gc}" "$FILE" > "$D/file.json"
jq '[.prune[].store, .verify[].store, (.gc | keys[])] | unique' "$D/file.json" > "$D/stores.json"
live() { # -> $1: what is live for the datastores the file names
  local k
  for k in prune verify; do
    on "proxmox-backup-manager $k-job list --output-format json" > "$D/$k.raw" 2>"$D/err" || { echo "could not read the $k jobs over SSH ($PBS): $(head -c 200 "$D/err")"; exit 3; }
  done
  on 'proxmox-backup-manager datastore list --output-format json' > "$D/ds.raw" 2>"$D/err" || { echo "could not read the datastores over SSH ($PBS): $(head -c 200 "$D/err")"; exit 3; }
  jq -S -n --slurpfile s "$D/stores.json" --slurpfile f "$D/file.json" --slurpfile p "$D/prune.raw" --slurpfile v "$D/verify.raw" --slurpfile d "$D/ds.raw" "
    def mine: [.[] | select(.store as \$x | \$s[0] | index(\$x))];
    {prune: (\$p[0] | mine | $PRUNE), verify: (\$v[0] | mine | $VERIFY),
     gc: ([\$d[0][] | select(.name as \$n | \$f[0].gc | has(\$n)) | {key: .name, value: (.\"gc-schedule\" // \"\")}] | from_entries)}" > "$1"
}
live "$D/live.json"
if [[ $cmd == export ]]; then cp "$D/live.json" "$FILE"; echo "wrote $FILE from what is live:"; cat "$FILE"; exit 0; fi
if diff -u --label "live on PBS" --label "git: $FILE" "$D/live.json" "$D/file.json" > "$D/diff"; then
  echo "in sync: $(jq '.prune | length' "$D/file.json") prune job(s), $(jq '.verify | length' "$D/file.json") verify job(s) and the garbage-collection times match the file"; exit 0
fi
cat "$D/diff"; echo
if [[ $cmd != --apply ]]; then
  echo "PBS differs from the file (lines with + are in git, lines with - are live). Nothing was changed: run again with --apply."; exit 1
fi
failed=0
for k in prune verify; do
  # Remove what is live but gone from the file or different; then create what is missing.
  jq -r --arg k "$k" --slurpfile f "$D/file.json" '.[$k][] | . as $l | select(($f[0][$k] | map(select(.id == $l.id)) | first) != $l) | .id' "$D/live.json" > "$D/remove"
  while IFS= read -r id; do
    if on "proxmox-backup-manager $k-job remove '$id'" > "$D/out" 2>&1; then echo "$k: removed $id"; else echo "$k: remove $id: FAILED: $(head -c 300 "$D/out")"; failed=1; fi
  done < "$D/remove"
  jq -r --arg k "$k" --slurpfile l "$D/live.json" '.[$k][] | . as $j | select(($l[0][$k] | map(select(.id == $j.id)) | first) != $j)
    | "\(.id)\tproxmox-backup-manager \($k)-job create \(.id | @sh) " + (to_entries | map(select(.key != "id")) | map("--" + .key + " " + (.value | tostring | @sh)) | join(" "))' "$D/file.json" > "$D/create"
  while IFS=$'\t' read -r id remote; do
    if on "$remote" > "$D/out" 2>&1; then echo "$k: created $id"; else echo "$k: create $id: FAILED: $(head -c 300 "$D/out")"; failed=1; fi
  done < "$D/create"
done
jq -r --slurpfile l "$D/live.json" '.gc | to_entries[] | select($l[0].gc[.key] != .value) | "\(.key)\t\(.value)"' "$D/file.json" > "$D/gc"
while IFS=$'\t' read -r store when; do
  if on "proxmox-backup-manager datastore update '$store' --gc-schedule '$when'" > "$D/out" 2>&1; then echo "gc: $store now at $when"; else echo "gc: $store: FAILED: $(head -c 300 "$D/out")"; failed=1; fi
done < "$D/gc"
live "$D/after.json"
if diff -u --label "live on PBS" --label "git: $FILE" "$D/after.json" "$D/file.json"; then
  echo "done: PBS now matches $FILE"
else echo "!!! NOT DONE: PBS still differs (above)"; failed=1; fi
[[ $failed == 1 ]] && exit 5
exit 0
