#!/usr/bin/env bash
# Everything in the homelab that runs on a timer, in one table: what, where, when, and when it
# last ran. Timers live in several places (Gitea workflows, systemd timers and cron on the hosts,
# Proxmox and PBS jobs, Kubernetes CronJobs); this reads them all. It changes nothing.
#
#   scripts/schedules.sh             print the table
#   scripts/schedules.sh --write     also write it to docs/Schedules.md (commit that: the diff of
#                                    the next run shows what was added, removed or re-timed)
#
# What it reads:
#   - .gitea/workflows/*.yaml in this checkout (cron lines) and ansible/semaphore/scheduled-jobs.tsv
#     (the templates the scheduled-jobs timers on Athena start; the timers themselves are read on Athena)
#   - on each host over SSH: the timers in /etc/systemd/system, /etc/cron.d and the crontabs
#     (cron files the distro ships are left out: e2scrub_all, sysstat, zfsutils-linux, ...)
#   - on the Proxmox hosts: the backup jobs (/etc/pve/jobs.cfg)
#   - on PBS: prune, verify and sync jobs, and each datastore's garbage-collection schedule
#   - on the Talos cluster: CronJobs (kubectl context admin@talos-minipc)
# What it does not read (set in their own UIs): TrueNAS tasks (snapshots, scrubs), UniFi's speed
# test, Renovate's own schedule (renovate.json).
# A host that cannot be reached is named in the table, not skipped silently.
# After the table it lists what needs fixing: timers that no HostTimerOverdue rule names, and
# anything still in plain cron.
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...). Needs jq.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
WRITE=${1:-}; OUT=docs/Schedules.md
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
HOSTS=("dock-prod hughboi@10.10.10.10" "athena hughboi@10.10.10.8" "runner hughboi@10.10.10.11" "pve-srv-1 root@10.10.10.1" "pve-srv-2 root@10.10.10.2" "pve-srv-3 root@10.10.10.3" "pve-srv-4 root@10.10.10.4" "pbs root@10.10.10.6")
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
RULES=apps/docker/monitoring/prometheus/rules/hosts.yaml   # HostTimerOverdue names the timers it watches
row() { printf '| %s | %s | %s | %s | %s | %s |\n' "$1" "$2" "$3" "$4" "$5" "$6" >> "$D/rows"; }
esc() { sed 's/|/\\|/g' <<<"$1"; }

# 1. Gitea workflows
for f in .gitea/workflows/*.yaml; do
  [[ -f $f ]] || continue
  grep -E '^\s*- cron:' "$f" | while IFS= read -r l; do
    c=$(sed -E 's/.*cron: *"([^"]*)".*/\1/' <<<"$l"); note=$(sed -nE 's/.*# *(.*)$/\1/p' <<<"$l")
    row "Gitea Actions" "\`${f##*/}\`" "\`$c\` (UTC)" "-" "-" "$(esc "${note:-workflow schedule}")"
  done
done
if [[ -f ansible/semaphore/scheduled-jobs.tsv ]]; then
  grep -vE '^\s*(#|$)' ansible/semaphore/scheduled-jobs.tsv | while IFS=$'\t' read -r c t _; do
    d=$(jq -r --arg n "$t" '.[] | select(.name == $n) | .description' ansible/semaphore/templates.json 2>/dev/null)
    row "Athena -> Semaphore" "$t" "$c" "-" "-" "$(esc "${d:-}")"
  done
fi

# 2-4. The hosts
REMOTE='
for t in /etc/systemd/system/*.timer; do [ -f "$t" ] || continue; u=${t##*/}
  s=$(grep -hE "^On(Calendar|BootSec|UnitActiveSec|UnitInactiveSec|StartupSec)=" "$t" | tr "\n" " ")
  en=$(systemctl is-enabled "$u" 2>/dev/null); la=$(systemctl show "$u" -p LastTriggerUSec --value)
  ne=$(systemctl show "$u" -p NextElapseUSecRealtime --value); de=$(systemctl show "${u%.timer}.service" -p Description --value)
  # never an empty field: tab is whitespace to read, so an empty one would shift the columns
  # (a timer on OnUnitActiveSec has no wall-clock next run)
  printf "timer\t%s\t%s\t%s\t%s\t%s\t%s\n" "${u%.timer}" "${s:--}" "${en:--}" "${la:--}" "${ne:--}" "${de:--}"
done
for f in /etc/cron.d/*; do [ -f "$f" ] || continue
  case ${f##*/} in e2scrub_all|sysstat|zfsutils-linux|anacron|popularity-contest|mdadm|.placeholder) continue ;; esac   # the distro, not ours
  grep -vE "^[[:space:]]*(#|$)|^[A-Za-z_]+=" "$f" | while IFS= read -r l; do printf "cron\t%s\t%s\n" "${f##*/}" "$l"; done
done
for u in "$(id -un)" root; do
  if [ "$u" = "$(id -un)" ]; then c=$(crontab -l 2>/dev/null); else c=$(sudo -n crontab -l -u root 2>/dev/null); fi
  printf "%s\n" "$c" | grep -vE "^[[:space:]]*(#|$)" | while IFS= read -r l; do printf "cron\t%s\t%s\n" "crontab of $u" "$l"; done
  [ "$(id -un)" = root ] && break
done
if [ -f /etc/pve/jobs.cfg ]; then
  awk "/^[a-z]+: /{if(id)print \"pvejob\t\" id \"\t\" sched \"\t\" en \"\t\" what; id=\$2; sched=\"\"; en=\"1\"; what=\"\"} /^\tschedule /{sub(/^\tschedule /,\"\"); sched=\$0} /^\tenabled /{en=\$2} /^\t(storage|vmid|all|pool) /{sub(/^\t/,\"\"); what=what \$0 \"; \"} END{if(id)print \"pvejob\t\" id \"\t\" sched \"\t\" en \"\t\" what}" /etc/pve/jobs.cfg
fi
if command -v proxmox-backup-manager >/dev/null 2>&1; then
  for k in prune-job verify-job sync-job; do printf "pbsjson\t%s\t%s\n" "$k" "$(proxmox-backup-manager $k list --output-format json 2>/dev/null | tr -d "\n")"; done
  printf "pbsjson\tdatastore\t%s\n" "$(proxmox-backup-manager datastore list --output-format json 2>/dev/null | tr -d "\n")"
fi
'
for h in "${HOSTS[@]}"; do
  name=${h%% *}; addr=${h#* }
  if ! ssh -o BatchMode=yes -o ConnectTimeout=8 -i "$KEY" "$addr" "bash -s" <<<"$REMOTE" > "$D/$name.tsv" 2>/dev/null; then
    row "$name" "(not reached)" "-" "-" "-" "ssh $addr failed: this host's timers are missing from the table"; continue
  fi
  while IFS=$'\t' read -r kind a b c d e f; do
    case $kind in
      timer)   [[ $c == enabled || $c == static ]] && st="" || st=" ($c)"
               [[ $f == - ]] && f=""
               row "$name" "$a (systemd timer)$st" "\`$(esc "${b% }")\`" "$d" "$e" "$(esc "$f")"
               grep -qE "([(|]${a}[)|]|\"${a}\\.timer\")" "$RULES" 2>/dev/null || echo "$name: $a.timer" >> "$D/unwatched" ;;
      cron)    echo "$name: $a" >> "$D/cron"
               row "$name" "$a (cron)" "\`$(esc "$(awk '{print $1,$2,$3,$4,$5}' <<<"$b")")\`" "-" "-" "$(esc "$(cut -d' ' -f6- <<<"$b" | cut -c1-90)")" ;;
      pvejob)  [[ $c == 0 ]] && st=" (disabled)" || st=""
               # every member of a Proxmox cluster lists the cluster's jobs: show each one once
               grep -qxF "$a|$b|$d" "$D/pvejobs" 2>/dev/null && continue; echo "$a|$b|$d" >> "$D/pvejobs"
               row "$name" "$a (Proxmox job)$st" "\`$(esc "$b")\`" "-" "-" "$(esc "$d")" ;;
      pbsjson) if [[ $a == datastore ]]; then
                 jq -r '.[]? | select(."gc-schedule" != null) | "\(.name)\t\(."gc-schedule")"' <<<"$b" 2>/dev/null | while IFS=$'\t' read -r ds s; do row "$name" "garbage collection: $ds (PBS)" "\`$s\`" "-" "-" "frees the space of pruned backups"; done
               else
                 jq -r '.[]? | "\(.id)\t\(.schedule // "none")\t\(.store // "")\t\(.disable // false)"' <<<"$b" 2>/dev/null | while IFS=$'\t' read -r id s store dis; do
                   [[ $dis == true ]] && st=" (disabled)" || st=""; row "$name" "$a $id (PBS)$st" "\`$s\`" "-" "-" "datastore $store"; done
               fi ;;
    esac
  done < "$D/$name.tsv"
done

# 5. Kubernetes CronJobs
if kubectl --context admin@talos-minipc get cronjobs -A -o json > "$D/cj.json" 2>/dev/null; then
  jq -r '.items[] | "\(.metadata.namespace)/\(.metadata.name)\t\(.spec.schedule)\t\(.spec.suspend // false)\t\(.status.lastSuccessfulTime // "-")"' "$D/cj.json" | while IFS=$'\t' read -r n s sus last; do
    [[ $sus == true ]] && st=" (suspended)" || st=""; row "Talos cluster" "$n (CronJob)$st" "\`$s\` (UTC)" "$last" "-" ""; done
else
  row "Talos cluster" "(not reached)" "-" "-" "-" "kubectl get cronjobs failed: CronJobs are missing from the table"
fi

{
  echo "# Schedules: everything that runs on a timer"
  echo
  echo "Written by \`scripts/schedules.sh --write\` on $(date +%F). Do not edit by hand: run the script again. \"Last run\" and \"Next run\" are as of that moment. Where a new job goes and how a missed run is noticed: [ansible/semaphore/README.md](../ansible/semaphore/README.md), section Schedules."
  echo
  echo "| Where | Job | Schedule | Last run | Next run | What |"
  echo "|---|---|---|---|---|---|"
  cat "$D/rows" 2>/dev/null
  echo
  echo "Not read by the script: TrueNAS tasks (snapshots, scrubs, replication), UniFi's speed test, Renovate's schedule (\`renovate.json\`)."
} > "$D/out.md"
cat "$D/out.md"
# To stderr, not into the table: things to fix rather than facts to record.
if [[ -s $D/unwatched ]]; then
  { echo; echo "Timers no alert watches (add each to its cadence in HostTimerOverdue, $RULES):"; sed 's/^/  /' "$D/unwatched"; } >&2
fi
if [[ -s $D/cron ]]; then
  { echo; echo "Jobs in plain cron (the rule is a systemd timer installed by a playbook):"; sort -u "$D/cron" | sed 's/^/  /'; } >&2
fi
# The page gets the front matter every doc has (docs/Writing-Docs.md, "Tags"); the terminal doesn't
if [[ $WRITE == --write ]]; then { printf -- '---\ntags: [area/ansible, type/reference]\n---\n\n'; cat "$D/out.md"; } > "$OUT"; echo; echo "wrote $OUT: commit it"; fi
