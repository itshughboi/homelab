#!/usr/bin/env bash
# TrueNAS periodic snapshot tasks from a reviewed file: storage/truenas/snapshots.tsv (its header says
# the columns). Talks to TrueNAS's own API (midclt) over SSH, like scripts/truenas-settings.sh.
#
#   scripts/truenas-snapshots.sh          show each task, live against the file (reads only)
#   scripts/truenas-snapshots.sh --apply  create the missing tasks, update the ones that differ, and
#                                         delete the tasks the file doesn't list (git is the whole list)
#   scripts/truenas-snapshots.sh export   list every live task in the file's format (reads only), to
#                                         adopt one made by hand
#
# A task is found by dataset + naming schema. A task on TrueNAS that is not in the file (made in the
# UI, or taken out of the file) is deleted by --apply. Snapshots are never touched: deleting a task
# keeps the snapshots it made (they no longer expire by themselves).
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${SNAPSHOTS_FILE:-storage/truenas/snapshots.tsv}
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply|export) ;; *) sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

# call <method> [arg...]: midclt on TrueNAS, each argument base64-encoded on the way (see truenas-users.sh).
call() {
  local m=$1 a="" x; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $m$a"
}

LIVE=$(call pool.snapshottask.query)
if [[ $MODE == export ]]; then
  jq -r '.[] | [.dataset, (if .recursive then "yes" else "no" end),
      "cron \(.schedule.minute) \(.schedule.hour) \(.schedule.dom) \(.schedule.month) \(.schedule.dow)",
      "\(.lifetime_value) \(.lifetime_unit)", .naming_schema, (if .enabled then "enabled" else "DISABLED" end)] | @tsv' <<<"$LIVE"
  exit 0
fi

# The task as TrueNAS stores it, from one line of the file (fields we compare and send).
want_json() { # dataset recursive every keep name
  local sched unit n
  case $3 in
    hourly)  sched='{"minute":"0","hour":"*","dom":"*","month":"*","dow":"*"}' ;;
    daily)   sched='{"minute":"0","hour":"3","dom":"*","month":"*","dow":"*"}' ;;
    weekly)  sched='{"minute":"30","hour":"3","dom":"*","month":"*","dow":"0"}' ;;
    monthly) sched='{"minute":"0","hour":"4","dom":"1","month":"*","dow":"*"}' ;;
    yearly)  sched='{"minute":"15","hour":"4","dom":"1","month":"1","dow":"*"}' ;;
    *) echo "$FILE: $1: every must be hourly, daily, weekly, monthly or yearly, not '$3'" >&2; exit 2 ;;
  esac
  [[ $4 =~ ^([0-9]+)([hdwmy])$ ]] || { echo "$FILE: $1: keep must look like 30d, 12w, 48h, 12m or 1y, not '$4'" >&2; exit 2; }
  n=${BASH_REMATCH[1]}
  case ${BASH_REMATCH[2]} in h) unit=HOUR ;; d) unit=DAY ;; w) unit=WEEK ;; m) unit=MONTH ;; y) unit=YEAR ;; esac
  jq -cn --arg d "$1" --argjson r "$([[ $2 == yes ]] && echo true || echo false)" --argjson s "$sched" \
    --argjson n "$n" --arg u "$unit" --arg name "$5" \
    '{dataset: $d, recursive: $r, schedule: $s, lifetime_value: $n, lifetime_unit: $u, naming_schema: $name, enabled: true}'
}
# The same fields of a live task, schedule without its begin/end window, to compare.
live_cmp() { jq -c '{dataset, recursive, schedule: (.schedule | {minute, hour, dom, month, dow}), lifetime_value, lifetime_unit, naming_schema, enabled}'; }

changes=0; seen=()
while IFS=$'\t' read -r ds rec every keep name _ || [[ -n ${ds:-} ]]; do
  [[ -z $ds || $ds == \#* ]] && continue
  [[ $rec == yes || $rec == no ]] || { echo "$FILE: $ds: recursive must be yes or no"; exit 2; }
  [[ $name == - || -z $name ]] && name="auto-$every-%Y-%m-%d_%H-%M"
  want=$(want_json "$ds" "$rec" "$every" "$keep" "$name")
  seen+=("$ds|$name")
  live=$(jq -c --arg d "$ds" --arg n "$name" '[.[] | select(.dataset == $d and .naming_schema == $n)] | first // empty' <<<"$LIVE")
  if [[ -z $live ]]; then
    echo "  create   $ds  $every, keep $keep  ($name)"; ((changes++)) || true
    [[ $MODE == --apply ]] && { call pool.snapshottask.create "$want" >/dev/null; echo "           done"; }
  elif [[ $(live_cmp <<<"$live" | jq -S .) == $(jq -S . <<<"$want") ]]; then
    echo "  ok       $ds  $every, keep $keep"
  else
    echo "  update   $ds  $every, keep $keep  (live: $(live_cmp <<<"$live" | jq -c '{recursive, schedule, lifetime_value, lifetime_unit, enabled}'))"; ((changes++)) || true
    [[ $MODE == --apply ]] && { call pool.snapshottask.update "$(jq -r .id <<<"$live")" "$want" >/dev/null; echo "           done"; }
  fi
done < "$FILE"

# Live tasks the file doesn't list: deleted by --apply (their snapshots stay).
while IFS=$'\t' read -r id ds name sched life; do
  printf '%s\n' "${seen[@]}" | grep -qxF "$ds|$name" && continue
  echo "  delete   $ds  $sched, keep $life  ($name): not in the file (its snapshots stay)"; ((changes++)) || true
  [[ $MODE == --apply ]] && { call pool.snapshottask.delete "$id" >/dev/null; echo "           done"; }
done < <(jq -r '.[] | [.id, .dataset, .naming_schema, "cron \(.schedule.minute) \(.schedule.hour) \(.schedule.dom) \(.schedule.month) \(.schedule.dow)", "\(.lifetime_value) \(.lifetime_unit)"] | @tsv' <<<"$LIVE")

if ((changes == 0)); then echo "TrueNAS matches $FILE"; exit 0; fi
[[ $MODE == --apply ]] && { echo "$changes changed."; exit 0; }
echo "$changes would change. Nothing was changed: run again with --apply."; exit 1
