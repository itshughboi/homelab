#!/usr/bin/env bash
# Proxmox backup jobs (Datacenter -> Backup) as a file in git: proxmox/backup-jobs.json. One entry
# per Proxmox installation (pve-srv-1 alone; "minipc" = the cluster of pve-srv-2/3/4), each with
# the address to reach it at and its jobs.
#
#   scripts/pve-backup-jobs.sh            show how the file differs from the live jobs (reads only)
#   scripts/pve-backup-jobs.sh --apply    the same, then create or change jobs so they match
#   scripts/pve-backup-jobs.sh export     overwrite the jobs in the file with the live ones
#
# A job, as Proxmox itself names things (pvesh get /cluster/backup):
#   { "id": "talos-nodes", "schedule": "03:30", "storage": "pbs", "vmid": "901,902",
#     "mode": "snapshot", "enabled": 1, "comment": "...", "notes-template": "{{guestname}}",
#     "prune-backups": {"keep-daily": "7"}, "node": "pve-srv-1" (only when tied to one node) }
# Other fields Proxmox reports (next-run, type, fleecing, notification-mode) are left alone.
# A live job that is not in the file is named, never deleted: remove it in the UI, or export.
# A field taken out of a job in the file is taken out of the live job too.
# No job here has prune-backups: the tokens Proxmox logs in to PBS with cannot delete, and
# retention is PBS's job (proxmox/pbs-jobs.json, scripts/pbs-jobs.sh).
#
# Talks to each installation over SSH as root and uses pvesh there, so no API token is stored.
# The storage a job writes to must exist first (the PBS one: ansible/playbooks/proxmox/pbs-storage).
# --apply refuses on a branch that does not contain the latest main; --apply --old-branch-ok
# skips that. Exit 1 when the file and the live jobs differ and nothing was applied.
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...). Needs jq.
# On merge it runs ON the Proxmox host instead (ansible/playbooks/proxmox/jobs-apply): LOCAL=1 runs
# pvesh right there instead of over SSH, ONLY=<name> limits it to that installation, and the
# branch check is skipped (the playbook copies the file from main).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=proxmox/backup-jobs.json
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export ]] || { sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
jq -e 'type == "object" and ([.[] | (.ssh | type == "string") and (.jobs | type == "array") and ([.jobs[] | (.id | type == "string")] | all)] | all)' "$FILE" >/dev/null 2>&1 \
  || { echo "$FILE has the wrong shape: { name: { \"ssh\": \"root@host\", \"jobs\": [ {\"id\": ...}, ... ] } }"; exit 4; }
if [[ $cmd == --apply && ${2:-} != --old-branch-ok && ${LOCAL:-} != 1 ]]; then
  git fetch -q origin main 2>/dev/null || { echo "NOT APPLIED: could not fetch origin/main to check that this branch is current. Fix the connection to Gitea, or add --old-branch-ok to skip the check."; exit 6; }
  if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "NOT APPLIED: branch $(git rev-parse --abbrev-ref HEAD) does not contain the latest main, so its $FILE may be an old one."
    echo "Switch to main (git switch main && git pull) or merge main into this branch, then run again. To apply anyway: --apply --old-branch-ok"
    exit 6
  fi
fi
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
# One shape for both sides: only the fields we manage, jobs sorted by id, keys sorted.
NORM='[.[] | {id, comment, enabled: (.enabled // 1), mode, node, "notes-template": ."notes-template", "prune-backups": ."prune-backups", schedule, storage, vmid} | with_entries(select(.value != null))] | sort_by(.id)'
if [[ ${LOCAL:-} == 1 ]]; then on() { bash -c "$2" < /dev/null; }   # on the host itself
else on() { ssh -o BatchMode=yes -o ConnectTimeout=8 -i "$KEY" "$1" "$2" < /dev/null; }; fi   # no stdin: ssh would eat the loop's input
live() { # name addr -> $D/name.live.json
  on "$2" 'pvesh get /cluster/backup --output-format json' > "$D/$1.raw" 2>"$D/err" \
    || { echo "$1: could not read the jobs over SSH ($2): $(head -c 200 "$D/err")"; return 1; }
  jq -S "$NORM" "$D/$1.raw" > "$D/$1.live.json"
}
differ=0; failed=0
cp "$FILE" "$D/new.json"
while IFS=$'\t' read -r name addr; do
  live "$name" "$addr" || { failed=1; continue; }
  if [[ $cmd == export ]]; then
    jq --arg n "$name" --slurpfile j "$D/$name.live.json" '.[$n].jobs = $j[0]' "$D/new.json" > "$D/new2.json" && mv "$D/new2.json" "$D/new.json"
    echo "$name: $(jq length "$D/$name.live.json") job(s) read"; continue
  fi
  jq -S --arg n "$name" ".[\$n].jobs | $NORM" "$FILE" > "$D/$name.file.json"
  # jobs that are live but not in the file: named, and left out of the comparison
  extra=$(jq -r --slurpfile f "$D/$name.file.json" '[.[].id] - [$f[0][].id] | .[]' "$D/$name.live.json")
  for id in $extra; do echo "$name: live job $id is not in $FILE (left alone)"; done
  jq -S --slurpfile f "$D/$name.file.json" '[.[] | select(.id as $i | $f[0] | any(.id == $i))]' "$D/$name.live.json" > "$D/$name.cmp.json"
  if diff -u --label "$name: live jobs" --label "git: $FILE" "$D/$name.cmp.json" "$D/$name.file.json" > "$D/diff"; then
    echo "$name: in sync ($(jq length "$D/$name.file.json") job(s))"; continue
  fi
  cat "$D/diff"; echo
  if [[ $cmd != --apply ]]; then differ=1; continue; fi
  # One pvesh call per job that is new or different. Values are quoted by jq (@sh) for the
  # remote shell; prune-backups goes over as keep-x=n,keep-y=m.
  jq -r --slurpfile l "$D/$name.cmp.json" '
    .[] | . as $j | ($l[0] | map(select(.id == $j.id)) | first) as $cur
    | select($cur != $j)
    | (to_entries | map(select(.key != "id")) | map("--" + .key + " " + ((if .key == "prune-backups" then (.value | to_entries | map(.key + "=" + (.value | tostring)) | join(",")) else (.value | tostring) end) | @sh)) | join(" ")) as $args
    | if $cur == null then "create\t\($j.id)\tpvesh create /cluster/backup --id \($j.id | @sh) \($args)"
      else (($cur | keys) - ($j | keys) | join(",")) as $gone
        | "change\t\($j.id)\tpvesh set /cluster/backup/\($j.id | @sh) \($args)" + (if $gone != "" then " --delete " + ($gone | @sh) else "" end) end' "$D/$name.file.json" > "$D/todo"
  while IFS=$'\t' read -r what id remote; do
    if on "$addr" "$remote" > "$D/out" 2>&1; then echo "$name: $what $id: done"
    else echo "$name: $what $id: FAILED: $(head -c 400 "$D/out")"; failed=1; fi
  done < "$D/todo"
  live "$name" "$addr" || { failed=1; continue; }
  jq -S --slurpfile f "$D/$name.file.json" '[.[] | select(.id as $i | $f[0] | any(.id == $i))]' "$D/$name.live.json" > "$D/$name.cmp.json"
  if diff -u --label "$name: live jobs" --label "git: $FILE" "$D/$name.cmp.json" "$D/$name.file.json"; then
    echo "$name: done, the live jobs now match the file"
  else echo "!!! $name: NOT DONE, the live jobs still differ (above)"; failed=1; fi
done < <(jq -r --arg only "${ONLY:-}" 'to_entries[] | select($only == "" or .key == $only) | "\(.key)\t\(.value.ssh)"' "$FILE")
if [[ $cmd == export && $failed == 0 ]]; then jq . "$D/new.json" > "$FILE"; echo "wrote $FILE from the live jobs"; fi
[[ $failed == 1 ]] && exit 5
if [[ $differ == 1 ]]; then echo "The live jobs differ (lines with + are in git, lines with - are live). Nothing was changed: run again with --apply."; exit 1; fi
exit 0
