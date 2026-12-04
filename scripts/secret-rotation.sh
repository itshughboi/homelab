#!/usr/bin/env bash
# Secret rotation schedule: docs/5-security/rotation.tsv says when each secret was last replaced
# and how often it should be. Changes nothing on any system.
#
#   scripts/secret-rotation.sh              list every secret: ok, due within 30 days, or overdue
#   scripts/secret-rotation.sh done NAME    set NAME's date to today in the file (then commit it)
#   scripts/secret-rotation.sh prom         Prometheus lines for the drift check (config-drift.sh):
#                                           homelab_secret_rotation_days_left{secret="..."}
# Exit code of the list: 0 nothing overdue, 1 something is overdue.
#
# Secrets that a playbook replaces by itself on a schedule ("automatic:" in the how column) get
# their date from /var/lib/homelab/rotated.tsv on Athena (name, date; written by
# ansible/playbooks/proxmox/tasks/record-rotation.yaml), not from a commit. The later of the two
# dates counts. ROTATED_FILE overrides the path. On the Mac that file is not there, so the list
# shows the date in git, marked "(Athena has the newer date, if any)".
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
FILE=docs/5-security/rotation.tsv
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
cmd=${1:-list}
case $cmd in
  list|prom)
    python3 - "$FILE" "$cmd" "${ROTATED_FILE:-/var/lib/homelab/rotated.tsv}" <<'PY'
import sys, datetime, os
path, mode, rotated = sys.argv[1], sys.argv[2], sys.argv[3]
today = datetime.date.today(); overdue = 0
auto = {}
if os.path.isfile(rotated):
    for line in open(rotated):
        f = line.rstrip("\n").split("\t")
        if len(f) >= 2 and f[0] and not f[0].startswith("#"):
            try: auto[f[0]] = datetime.date.fromisoformat(f[1])
            except ValueError: pass
for line in open(path):
    if not line.strip() or line.startswith("#"): continue
    name, last, days, how = (line.rstrip("\n").split("\t") + [""] * 4)[:4]
    note = ""
    if name in auto and auto[name] > datetime.date.fromisoformat(last):
        last = auto[name].isoformat(); note = " (date from Athena)"
    elif how.startswith("automatic") and not os.path.isfile(rotated):
        note = " (Athena has the newer date, if any)"
    left = (datetime.date.fromisoformat(last) + datetime.timedelta(days=int(days)) - today).days
    if mode == "prom":
        print(f'homelab_secret_rotation_days_left{{secret="{name}"}} {left}')
        continue
    state = "OVERDUE" if left < 0 else ("due soon" if left <= 30 else "ok")
    overdue |= left < 0
    print(f"{state:<9} {name:<24} last {last}, every {days} days, {left} days left{note}")
    if left <= 30: print(f"          how: {how}")
sys.exit(1 if overdue else 0)
PY
    ;;
  done)
    name=${2:?done needs a name from $FILE}
    awk -F'\t' -v n="$name" '!/^#/ && $1 == n {f=1} END {exit !f}' "$FILE" || { echo "no secret named $name in $FILE"; exit 2; }
    today=$(python3 -c 'import datetime; print(datetime.date.today())')
    awk -F'\t' -v OFS='\t' -v n="$name" -v d="$today" '!/^#/ && $1 == n {$2 = d} {print}' "$FILE" > "$FILE.new" && mv "$FILE.new" "$FILE"
    echo "$name: replaced on $today. Commit $FILE." ;;
  *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
