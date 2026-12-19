#!/usr/bin/env bash
# TrueNAS system settings from a reviewed file: storage/truenas/settings.tsv (its header says the
# columns). Talks to TrueNAS's own API (midclt) over SSH, like scripts/truenas-users.sh.
#
#   scripts/truenas-settings.sh          show each setting, live against the file (reads only)
#   scripts/truenas-settings.sh --apply  change the ones that differ, check again
#
# A key the running TrueNAS doesn't have (renamed or removed in a newer version) is reported with
# "?" and skipped: check the API docs of that version and update the file.
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${SETTINGS_FILE:-storage/truenas/settings.tsv}
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply) ;; *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

# call <method> [arg...]: midclt on TrueNAS, each argument base64-encoded on the way (see truenas-users.sh).
call() {
  local m=$1 a="" x; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $m$a"
}

check() {   # prints one line per setting, returns the number that differ
  local diff=0 ns key want why live
  declare -gA CFG=()
  while IFS=$'\t' read -r ns key want why || [[ -n ${ns:-} ]]; do
    [[ -z $ns || $ns == \#* ]] && continue
    [[ $ns =~ ^[a-z.]+$ && $key =~ ^[a-z_]+$ ]] || { echo "$FILE: bad line: $ns $key"; exit 2; }
    jq . >/dev/null 2>&1 <<<"$want" || { echo "$FILE: $ns $key: the value is not JSON: $want"; exit 2; }
    [[ -n ${CFG[$ns]:-} ]] || CFG[$ns]=$(call "$ns.config")
    if ! jq -e --arg k "$key" 'has($k)' >/dev/null <<<"${CFG[$ns]}"; then
      echo "  ?        $ns $key: not in this TrueNAS version (skipped)"; continue
    fi
    live=$(jq -c --arg k "$key" '.[$k]' <<<"${CFG[$ns]}")
    if [[ $(jq -c . <<<"$want") == "$live" ]]; then
      echo "  ok       $ns $key = $live"
    else
      echo "  change   $ns $key: $live -> $want   ($why)"; ((diff++)) || true
      TODO+=("$ns"$'\t'"$key"$'\t'"$want")
    fi
  done <"$FILE"
  return "$diff"
}

TODO=()
set +e; check; n=$?; set -e
if ((n == 0)); then echo "TrueNAS matches $FILE"; exit 0; fi
if [[ $MODE != --apply ]]; then echo "$n would change. Nothing was changed: run again with --apply."; exit 1; fi
for t in "${TODO[@]}"; do
  IFS=$'\t' read -r ns key want <<<"$t"
  call "$ns.update" "$(jq -cn --arg k "$key" --argjson v "$want" '{($k): $v}')" >/dev/null
  echo "  changed  $ns $key"
done
TODO=(); set +e; check >/dev/null; n=$?; set -e
((n == 0)) && echo "done: TrueNAS matches $FILE" || { echo "still differs after --apply: run again without it to see"; exit 1; }
