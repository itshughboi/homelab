#!/usr/bin/env bash
# TrueNAS datasets from a reviewed file: storage/truenas/datasets.tsv (its header says the columns).
# Talks to TrueNAS's own API (midclt) over SSH, like scripts/truenas-nfs.sh.
#
#   scripts/truenas-datasets.sh          show what is missing or different (reads only)
#   scripts/truenas-datasets.sh --apply  create the missing datasets, set the owners, check again
#   scripts/truenas-datasets.sh keys     save the keys of the key-encrypted datasets, encrypted with
#                                        SOPS, in storage/truenas/dataset-keys.secrets.sops.yaml
#
# Create-only: never deletes, renames or re-encrypts a dataset (a wrong encryption is reported:
# fixing it means a new dataset and moving the data). The owner is set on the top folder only.
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64 (keys: sops too).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${DATASETS_FILE:-storage/truenas/datasets.tsv}
KEYS=storage/truenas/dataset-keys.secrets.sops.yaml
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply|keys) ;; *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

# call [-j] <method> [arg...]: midclt on TrueNAS (-j: the method is a job, wait for it). Each
# argument travels base64-encoded and is decoded there, so spaces and JSON quotes never meet a shell.
call() {
  local j="" m a="" x
  if [[ $1 == -j ]]; then j="-j "; shift; fi
  m=$1; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  # -n: never read stdin. The loops below read the file on stdin; ssh would swallow the rest of it.
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $j$m$a"
}
q() { jq -cn --arg v "$2" "[[\"$1\", \"=\", \$v]]"; }   # q <field> <value>: a query filter

if [[ $MODE == keys ]]; then
  command -v sops >/dev/null || { echo "sops not found"; exit 2; }
  json='{}'
  while IFS=$'\t' read -r ds enc _ _ || [[ -n ${ds:-} ]]; do
    [[ -z $ds || $ds == \#* || $enc != key ]] && continue
    k=$(call pool.dataset.export_key "$ds" | jq -r '. // empty' 2>/dev/null || true)
    [[ -n $k ]] || { echo "no key for $ds (does it exist? scripts/truenas-datasets.sh --apply)"; exit 2; }
    json=$(jq -c --arg d "$ds" --arg k "$k" '. + {($d): $k}' <<<"$json"); unset k
  done < "$FILE"
  printf '%s' "$json" | sops --encrypt --input-type json --output-type yaml --filename-override "$KEYS" /dev/stdin > "$KEYS.new"
  unset json
  mv "$KEYS.new" "$KEYS"
  echo "saved the dataset keys in $KEYS - commit it"
  exit 0
fi

changes=0; todo=()
while IFS=$'\t' read -r ds enc owner purpose || [[ -n ${ds:-} ]]; do
  [[ -z $ds || $ds == \#* ]] && continue
  [[ $enc == inherit || $enc == key ]] || { echo "$FILE: encryption must be inherit or key: $ds"; exit 2; }
  [[ $ds == */* ]] || { echo "$FILE: not a dataset under a pool: $ds"; exit 2; }
  live=$(call pool.dataset.query "$(q id "$ds")" | jq -c '.[0] // empty')
  if [[ -z $live ]]; then
    body=$(jq -cn --arg n "$ds" --arg c "$purpose" '{name: $n, type: "FILESYSTEM", comments: $c}')
    [[ $enc == key ]] && body=$(jq -c '. + {encryption: true, inherit_encryption: false, encryption_options: {generate_key: true}}' <<<"$body")
    echo "+ create   $ds  ($enc${owner:+, owner $owner})"; todo+=("create|$ds|$body|$owner"); ((++changes))
    continue
  fi
  note=""
  root=$(jq -r '.encryption_root // empty' <<<"$live")
  if [[ $enc == key && $root != "$ds" ]]; then note+=" ! wants its own key, has ${root:-no encryption} (not changed: needs a new dataset)"; fi
  if [[ $enc == inherit && $root == "$ds" ]]; then note+=" ! has its own key, the file says inherit (not changed)"; fi
  if [[ $owner != - ]]; then
    st=$(call filesystem.stat "/mnt/$ds")
    wu=$(call user.query "$(q username "${owner%%:*}")" | jq -r '.[0].uid // empty')
    wg=$(call group.query "$(q group "${owner#*:}")" | jq -r '.[0].gid // empty')
    [[ -n $wu && -n $wg ]] || { echo "$ds: no user or group $owner on TrueNAS"; exit 2; }
    if [[ $(jq -r .uid <<<"$st") != "$wu" || $(jq -r .gid <<<"$st") != "$wg" ]]; then
      echo "~ owner    $ds  $(jq -r '"\(.uid):\(.gid)"' <<<"$st") -> $owner ($wu:$wg)$note"; todo+=("owner|$ds||$owner"); ((++changes))
      continue
    fi
  fi
  echo "  ok       $ds$note"
done < "$FILE"

if ((changes == 0)); then echo "TrueNAS datasets match $FILE."; exit 0; fi
if [[ $MODE != --apply ]]; then echo "$changes to change. To do it: scripts/truenas-datasets.sh --apply"; exit 1; fi
for t in "${todo[@]}"; do
  IFS='|' read -r op ds body owner <<<"$t"
  [[ $op == create ]] && call pool.dataset.create "$body" >/dev/null
  if [[ $owner != - ]]; then
    call -j filesystem.chown "$(jq -cn --arg p "/mnt/$ds" --arg u "${owner%%:*}" --arg g "${owner#*:}" '{path: $p, user: $u, group: $g}')" >/dev/null
  fi
done
if awk -F'\t' '!/^#/ && $2=="key"' "$FILE" | grep -q .; then
  echo "key-encrypted datasets are in the file: save their keys with scripts/truenas-datasets.sh keys"
fi
echo "applied; checking again:"
exec "$0"
