#!/usr/bin/env bash
# TrueNAS's SMB shares from a reviewed file: storage/truenas/smb-shares.tsv (another file:
# SMB_FILE=<file>). Talks to TrueNAS's own API (midclt) over SSH, as a Full Admin user with a key.
#
#   scripts/truenas-smb.sh            show what would change (reads only)
#   scripts/truenas-smb.sh --apply    create the missing shares, then check again
#   scripts/truenas-smb.sh rename OLD NEW [--apply]
#                                     give a share a new name and the path the file lists for NEW (after
#                                     its dataset was renamed); NEW must be in the file and OLD not
#
# Create-only, except rename: it never changes or deletes a share otherwise. A share in the file whose path differs on TrueNAS
# is reported; a live share that is not in the file is left alone. Who may read and write is the
# dataset's access list (storage/truenas/datasets.tsv), not the share.
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${SMB_FILE:-storage/truenas/smb-shares.tsv}
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply|rename) ;; *) sed -n '2,16p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

# Arguments travel base64-encoded, so spaces and JSON quotes never meet a shell.
call() {
  local m=$1 a="" x; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $m$a"
}
live=$(call sharing.smb.query) || { echo "could not read the SMB shares from $TUSER@$HOST"; exit 2; }

if [[ $MODE == rename ]]; then
  old=${2:-}; new=${3:-}
  [[ -n $old && -n $new ]] || { echo "usage: scripts/truenas-smb.sh rename OLD NEW [--apply]"; exit 2; }
  row=$(awk -F'\t' -v n="$new" '!/^#/ && $1 == n' "$FILE"); [[ -n $row ]] || { echo "$new is not in $FILE: change the file first"; exit 2; }
  ! awk -F'\t' -v n="$old" '!/^#/ && $1 == n {f=1} END {exit !f}' "$FILE" || { echo "$old is still in $FILE"; exit 2; }
  IFS=$'\t' read -r _ path comment <<<"$row"
  s=$(jq -c --arg n "$old" 'first(.[] | select(.name == $n)) // empty' <<<"$live"); [[ -n $s ]] || { echo "no share $old on TrueNAS"; exit 2; }
  [[ -z $(jq -r --arg n "$new" 'first(.[] | select(.name == $n) | .id) // empty' <<<"$live") ]] || { echo "a share $new exists already"; exit 2; }
  echo "~ rename   share $old ($(jq -r .path <<<"$s")) -> $new ($path)"
  echo "Disconnect it on the Mac first. Run it after the dataset is renamed (scripts/truenas-datasets.sh rename)."
  if [[ ${4:-} != --apply ]]; then echo "To do it: scripts/truenas-smb.sh rename $old $new --apply"; exit 1; fi
  call sharing.smb.update "$(jq -r .id <<<"$s")" "$(jq -cn --arg n "$new" --arg p "$path" --arg c "$comment" '{name: $n, path: $p, comment: $c}')" >/dev/null
  echo "renamed; checking again:"
  exec "$0"
fi

changes=0; differs=0; todo=()
while IFS=$'\t' read -r name path comment || [[ -n ${name:-} ]]; do
  [[ -z $name || $name == \#* ]] && continue
  [[ $path == /mnt/* ]] || { echo "$FILE: path must start with /mnt/: $path"; exit 2; }
  cur=$(jq -r --arg n "$name" 'first(.[] | select(.name == $n) | .path) // empty' <<<"$live")
  if [[ -z $cur ]]; then
    echo "+ create   $name  $path"; ((++changes))
    todo+=("$(jq -cn --arg n "$name" --arg p "$path" --arg c "$comment" '{name: $n, path: $p, comment: $c, purpose: "DEFAULT_SHARE"}')")
  elif [[ $cur != "$path" ]]; then
    echo "? differs  $name is $cur on TrueNAS, $path in the file (left alone)"; differs=1
  else echo "  ok       $name"; fi
done < "$FILE"

if ((changes == 0)); then echo "nothing to create."; exit $differs; fi
if [[ $MODE != --apply ]]; then echo "$changes to create. To do it: scripts/truenas-smb.sh --apply"; exit 1; fi
for body in "${todo[@]}"; do call sharing.smb.create "$body" >/dev/null; done
echo "applied; checking again:"
exec "$0"
