#!/usr/bin/env bash
# TrueNAS datasets from a reviewed file: storage/truenas/datasets.tsv (its header says the columns).
# Talks to TrueNAS's own API (midclt) over SSH, like scripts/truenas-nfs.sh.
#
#   scripts/truenas-datasets.sh          show what is missing or different (reads only)
#   scripts/truenas-datasets.sh --apply  create the missing datasets, set the owners and the access
#                                        entries of their top folders, check again
#   scripts/truenas-datasets.sh export   print every live dataset in the file's format (reads only),
#                                        to bring one from before the file into it as it is
#   scripts/truenas-datasets.sh reown DATASET [--apply]
#                                        give every file and folder already in one dataset the
#                                        file's owner and access entries (after an owner changed);
#                                        without --apply it only says what it would do
#   scripts/truenas-datasets.sh rename OLD NEW [--apply]
#                                        rename a dataset in place (its data, key and snapshots stay);
#                                        NEW must be in the file and OLD not; it lists the shares and
#                                        snapshot tasks that name OLD, which are changed by their own
#                                        scripts afterwards; without --apply it only says what it would do
#   scripts/truenas-datasets.sh keys     save the key of every encryption root on TrueNAS (the pool's
#                                        top dataset too), encrypted with SOPS, in
#                                        storage/truenas/dataset-keys.secrets.sops.yaml (each must be a
#                                        64-character hex key, or nothing is saved)
#   scripts/truenas-datasets.sh encryption
#                                        every dataset on TrueNAS and what encrypts it: its own key,
#                                        a parent's (which), or NOT ENCRYPTED (reads only)
#
# Create-only: never deletes or re-encrypts a dataset, and renames one only with the rename command. One change in place: a dataset with
# its own key that the file says inherit is put under its parent's key (zfs change-key -i, no data
# rewritten). Any other wrong encryption is reported: fixing it means a new dataset and moving the data. The owner and the access entries are set on
# the top folder only; what is created below inherits the entries. Only reown touches existing files,
# and only their owner and access list: nothing is moved, renamed or deleted.
# Access entries need NFSv4 ACLs: a dataset made here with entries gets them; one that exists with
# POSIX ACLs is reported and its entries are left alone. Entries not in the file are kept, unless
# the access list starts with = (exact: the owner and the listed users, nobody else; datasets.tsv).
# The owners must exist first: scripts/truenas-users.sh.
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
case $MODE in ""|--apply|keys|reown|export|encryption|rename) ;; *) sed -n '2,31p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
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
  # Every encryption root TrueNAS has, not only the file's "key" lines: the pool's top dataset
  # (The Archive) is encrypted too and is in no file. A passphrase root has no key to export: it is
  # named, and its passphrase belongs in Vaultwarden.
  roots=$(call pool.dataset.query '[["type", "=", "FILESYSTEM"]]' \
    | jq -r '.[] | select(.encryption_root == .id) | [.id, ((.key_format.value // .key_format // "?") | tostring)] | @tsv')
  [[ -n $roots ]] || { echo "no encrypted dataset on TrueNAS: nothing to save"; exit 0; }
  json='{}'
  while IFS=$'\t' read -r ds fmt; do
    if [[ $fmt == PASSPHRASE ]]; then echo "$ds: encrypted with a passphrase (no key to save): keep the passphrase in Vaultwarden"; continue; fi
    # export_key is a job: without -j midclt returns the job's number, not the key (how the file
    # held two six-digit numbers until 2026-12-18). A key is 64 hex characters; anything else stops.
    # midclt -j shows its progress on stderr and prints a text result bare (no JSON quotes): take the
    # last line of stdout and drop quotes if there are any.
    k=$(call -j pool.dataset.export_key "$ds" 2>/dev/null | tail -n 1 | tr -d '"[:space:]' || true)
    [[ $k =~ ^[0-9a-fA-F]{64}$ ]] || { unset k; echo "$ds: TrueNAS did not return a 64-character hex key: nothing saved"; exit 2; }
    json=$(jq -c --arg d "$ds" --arg k "$k" '. + {($d): $k}' <<<"$json"); unset k
    echo "$ds: key read"
  done <<<"$roots"
  n=$(jq 'length' <<<"$json")
  printf '%s' "$json" | sops --encrypt --input-type json --output-type yaml --filename-override "$KEYS" /dev/stdin > "$KEYS.new"
  unset json
  mv "$KEYS.new" "$KEYS"
  echo "saved $n dataset keys in $KEYS - commit it"
  exit 0
fi

# ids <user:group>: "uid gid" on TrueNAS, or fails.
ids() {
  local u g
  u=$(call user.query "$(q username "${1%%:*}")" | jq -r '.[0].uid // empty')
  g=$(call group.query "$(q group "${1#*:}")" | jq -r '.[0].gid // empty')
  [[ -n $u && -n $g ]] || { echo "no user or group $1 on TrueNAS (scripts/truenas-users.sh --apply makes the service users)" >&2; return 1; }
  echo "$u $g"
}
# wanted <access>: the file's entries as JSON, [{id: <uid>, perm: "MODIFY"}, ...].
wanted() {
  local out='[]' e u
  [[ $1 == - ]] && { echo '[]'; return; }
  local list=${1#=}
  for e in ${list//,/ }; do
    [[ $e =~ ^[a-z][a-z0-9_-]*:(traverse|read|modify|full_control)$ ]] || { echo "$FILE: an access entry is user:traverse, user:read, user:modify or user:full_control: $e" >&2; return 1; }
    u=$(call user.query "$(q username "${e%%:*}")" | jq -r '.[0].uid // empty')
    [[ -n $u ]] || { echo "no user ${e%%:*} on TrueNAS" >&2; return 1; }
    out=$(jq -c --argjson u "$u" --arg p "${e#*:}" '. + [{id: $u, perm: ($p | ascii_upcase)}]' <<<"$out")
  done
  echo "$out"
}
# dacl <dataset> <access>: prints "posix" when the dataset has no NFSv4 ACL, nothing when every
# entry of the file is there (allow, inherited by files and folders), otherwise the whole access
# list as it should be: the live one with the file's entries put in place.
# An access list that starts with = is exact: the list is the owner (full control, this folder only)
# plus the file's entries, and nothing else: other users, group@ and everyone@ are removed.
dacl() {
  local acl w
  w=$(wanted "$2") || return 1
  acl=$(call filesystem.getacl "/mnt/$1" true)
  [[ $(jq -r .acltype <<<"$acl") == NFS4 ]] || { echo posix; return; }
  if [[ $2 == =* ]]; then
    jq -c --argjson w "$w" '
      def fl(e): if e.perm == "TRAVERSE" then "NOINHERIT" else "INHERIT" end;
      def has(e): any(.[]; .tag == "USER" and .id == e.id and .type == "ALLOW" and .perms.BASIC == e.perm and .flags.BASIC == fl(e));
      (.acl | map(del(.who))) as $live
      | if ($live | length) == ($w | length) + 1
           and any($live[]; .tag == "owner@" and .type == "ALLOW" and .perms.BASIC == "FULL_CONTROL" and .flags.BASIC == "NOINHERIT")
           and all($w[]; . as $e | $live | has($e))
        then empty
        else [{tag: "owner@", id: -1, type: "ALLOW", perms: {BASIC: "FULL_CONTROL"}, flags: {BASIC: "NOINHERIT"}}]
             + [$w[] | {tag: "USER", id: .id, type: "ALLOW", perms: {BASIC: .perm}, flags: {BASIC: fl(.)}}] end' <<<"$acl"
    return
  fi
  jq -c --argjson w "$w" '
    def fl(e): if e.perm == "TRAVERSE" then "NOINHERIT" else "INHERIT" end;
    def has(e): any(.[]; .tag == "USER" and .id == e.id and .type == "ALLOW" and .perms.BASIC == e.perm and .flags.BASIC == fl(e));
    (.acl | map(del(.who))) as $live
    | if all($w[]; . as $e | $live | has($e)) then empty
      else reduce $w[] as $e ($live; map(select((.tag == "USER" and .id == $e.id) | not))
             + [{tag: "USER", id: $e.id, type: "ALLOW", perms: {BASIC: $e.perm}, flags: {BASIC: fl($e)}}]) end' <<<"$acl"
}
# setacl <dataset> <dacl> <recursive: true|false>
setacl() {
  call -j filesystem.setacl "$(jq -cn --arg p "/mnt/$1" --argjson d "$2" --argjson r "$3" \
    '{path: $p, dacl: $d, acltype: "NFS4", options: {recursive: $r, traverse: false}}')" >/dev/null
}
chown_() {   # chown_ <dataset> <user:group> <recursive: true|false>
  call -j filesystem.chown "$(jq -cn --arg p "/mnt/$1" --arg u "${2%%:*}" --arg g "${2#*:}" --argjson r "$3" \
    '{path: $p, user: $u, group: $g, options: {recursive: $r, traverse: false}}')" >/dev/null
}

if [[ $MODE == encryption ]]; then
  # Names and encryption only. A dataset is encrypted when it has an encryption root: its own
  # ("own key") or a parent's ("from <parent>").
  call pool.dataset.query '[["type", "=", "FILESYSTEM"]]' \
    | jq -r '.[] | select(.id | test("(^|/)(\\.system|ix-apps|ix-applications|\\.ix-virt)(/|$)") | not)
        | [.id, (if .encryption_root == null then "NOT ENCRYPTED" elif .encryption_root == .id then "own key" else "from \(.encryption_root)" end),
           (if .locked then "locked" else "" end)] | @tsv' \
    | sort | column -t -s $'\t'
  exit 0
fi

if [[ $MODE == export ]]; then
  # Owner and entries as names; an entry that isn't a plain inherited allow for a user is not shown.
  call pool.dataset.query '[["type", "=", "FILESYSTEM"]]' \
    | jq -r '.[] | select(.id | test("(^|/)(\\.system|ix-apps|ix-applications|\\.ix-virt)(/|$)") | not)
        | [.id, (if .encryption_root == .id then "key" else "inherit" end), (.locked // false | tostring), (.comments.value // "-")] | @tsv' \
    | while IFS=$'\t' read -r ds enc locked purpose; do
        [[ $ds == */* ]] || continue
        owner="?"; access="-"
        if [[ $locked != true ]]; then
          st=$(call filesystem.stat "/mnt/$ds" 2>/dev/null || true)
          [[ -z $st ]] || owner=$(jq -r '"\(.user // .uid):\(.group // .gid)"' <<<"$st")
          acl=$(call filesystem.getacl "/mnt/$ds" true true 2>/dev/null || true)
          [[ -z $acl ]] || access=$(jq -r '[.acl[]? | select(.tag == "USER" and .type == "ALLOW" and (.perms.BASIC // "") != "" and .flags.BASIC == "INHERIT")
              | "\(.who // .id):\(.perms.BASIC | ascii_downcase)"] | if length > 0 then join(",") else "-" end' <<<"$acl")
        fi
        printf '%s\t%s\t%s\t%s\t%s\n' "$ds" "$enc" "$owner" "$access" "$purpose"
      done
  exit 0
fi

if [[ $MODE == rename ]]; then
  old=${2:-}; new=${3:-}
  [[ -n $old && -n $new ]] || { echo "usage: scripts/truenas-datasets.sh rename \"The Archive/Old\" \"The Archive/New\" [--apply]"; exit 2; }
  awk -F'\t' -v d="$new" '!/^#/ && $1 == d {f=1} END {exit !f}' "$FILE" || { echo "$new is not in $FILE: change the file first"; exit 2; }
  ! awk -F'\t' -v d="$old" '!/^#/ && $1 == d {f=1} END {exit !f}' "$FILE" || { echo "$old is still in $FILE"; exit 2; }
  [[ -n $(call pool.dataset.query "$(q id "$old")" | jq -c '.[0] // empty') ]] || { echo "$old does not exist on TrueNAS"; exit 2; }
  [[ -z $(call pool.dataset.query "$(q id "$new")" | jq -c '.[0] // empty') ]] || { echo "$new exists already on TrueNAS"; exit 2; }
  [[ $(call core.get_methods | jq 'has("pool.dataset.rename")') == true ]] || { echo "this TrueNAS has no pool.dataset.rename: nothing changed"; exit 2; }
  echo "~ rename   $old -> $new (data, encryption key and snapshots stay with it)"
  echo "Shares and snapshot tasks that name it (change them after, with their own scripts):"
  call sharing.nfs.query | jq -r --arg p "/mnt/$old" '.[] | select(.path == $p or (.path | startswith($p + "/"))) | "  NFS share \(.path)"'
  call sharing.smb.query | jq -r --arg p "/mnt/$old" '.[] | select(.path == $p or (.path | startswith($p + "/"))) | "  SMB share \(.name) \(.path)"'
  call pool.snapshottask.query | jq -r --arg d "$old" '.[] | select(.dataset == $d) | "  snapshot task \(.naming_schema) (\(.lifetime_value) \(.lifetime_unit))"'
  echo "Stop what uses it first (Mac SMB mounts, apps). Afterwards: truenas-smb.sh rename, truenas-snapshots.sh --apply, truenas-datasets.sh keys."
  if [[ ${4:-} != --apply ]]; then echo "To do it: scripts/truenas-datasets.sh rename \"$old\" \"$new\" --apply"; exit 1; fi
  call -j pool.dataset.rename "$old" "$(jq -cn --arg n "$new" '{new_name: $n}')" >/dev/null
  echo "renamed; checking again:"
  exec "$0"
fi

if [[ $MODE == reown ]]; then
  want=${2:-}; [[ -n $want ]] || { echo "which dataset? scripts/truenas-datasets.sh reown \"The Archive/Name\" [--apply]"; exit 2; }
  row=$(awk -F'\t' -v d="$want" '!/^#/ && $1 == d' "$FILE")
  [[ -n $row ]] || { echo "$want is not in $FILE"; exit 2; }
  IFS=$'\t' read -r ds _ owner access _ <<<"$row"
  [[ $owner != - ]] || { echo "$ds has no owner in $FILE"; exit 2; }
  ids "$owner" >/dev/null || exit 2
  [[ -n $(call pool.dataset.query "$(q id "$ds")" | jq -c '.[0] // empty') ]] || { echo "$ds does not exist on TrueNAS"; exit 2; }
  d=$(dacl "$ds" "$access") || exit 2
  if [[ $d == posix ]]; then d=""; note="its access list is left alone (POSIX ACLs)"
  else
    [[ -n $d ]] || d=$(call filesystem.getacl "/mnt/$ds" true | jq -c '.acl | map(del(.who))')
    rest="plus owner, group and everyone as they are"; [[ $access == =* ]] && rest="plus the owner, and nobody else"
    note="and the top folder's access list ($(jq -r '[.[] | select(.tag == "USER") | "user \(.id) \(.perms.BASIC // "custom")"] | join(", ")' <<<"$d"), $rest)"
  fi
  echo "Every file and folder under /mnt/$ds gets the owner $owner, $note."
  echo "Stop what writes there first. Nothing is moved, renamed or deleted. A large dataset takes a while."
  if [[ ${3:-} != --apply ]]; then echo "To do it: scripts/truenas-datasets.sh reown \"$ds\" --apply"; exit 1; fi
  chown_ "$ds" "$owner" true
  [[ -z $d ]] || setacl "$ds" "$d" true
  echo "done: $(call filesystem.stat "/mnt/$ds" | jq -r '"/mnt/'"$ds"' is now \(.user // .uid):\(.group // .gid)"')"
  exit 0
fi

changes=0; todo=()
while IFS=$'\t' read -r ds enc owner access purpose || [[ -n ${ds:-} ]]; do
  [[ -z $ds || $ds == \#* ]] && continue
  [[ $enc == inherit || $enc == key ]] || { echo "$FILE: encryption must be inherit or key: $ds"; exit 2; }
  [[ $ds == */* ]] || { echo "$FILE: not a dataset under a pool: $ds"; exit 2; }
  [[ -n ${purpose:-} ]] || { echo "$FILE: five columns (dataset, encryption, owner, access, purpose): $ds"; exit 2; }
  [[ $owner == - ]] || want_ids=$(ids "$owner") || exit 2
  wanted "$access" >/dev/null || exit 2
  live=$(call pool.dataset.query "$(q id "$ds")" | jq -c '.[0] // empty')
  if [[ -z $live ]]; then
    body=$(jq -cn --arg n "$ds" --arg c "$purpose" '{name: $n, type: "FILESYSTEM", comments: $c}')
    [[ $enc == key ]] && body=$(jq -c '. + {encryption: true, inherit_encryption: false, encryption_options: {generate_key: true}}' <<<"$body")
    [[ $access != - ]] && body=$(jq -c '. + {acltype: "NFSV4", aclmode: "PASSTHROUGH"}' <<<"$body")
    echo "+ create   $ds  ($enc, owner $owner, access $access)"; todo+=("create|$ds|$body|$owner|$access"); ((++changes))
    continue
  fi
  note=""; fix=""; queued=""
  root=$(jq -r '.encryption_root // empty' <<<"$live")
  if [[ $enc == key && $root != "$ds" ]]; then note+=" ! wants its own key, has ${root:-no encryption} (not changed: needs a new dataset)"; fi
  if [[ $enc == inherit && $root == "$ds" ]]; then
    # Its own key, the file says inherit: put it under the parent's key in place (zfs change-key -i:
    # the data's own key is re-wrapped with the parent's, nothing is rewritten or copied). Only when
    # the parent is encrypted and both are unlocked; otherwise it is reported and left alone.
    plive=$(call pool.dataset.query "$(q id "${ds%/*}")" | jq -c '.[0] // empty')
    if [[ -z $(jq -r '.encryption_root // empty' <<<"$plive") ]]; then note+=" ! has its own key, the file says inherit, the parent is not encrypted (not changed)"
    elif [[ $(jq -r '.locked // false' <<<"$live") == true || $(jq -r '.locked // false' <<<"$plive") == true ]]; then note+=" ! has its own key, the file says inherit: unlock it and its parent first (not changed)"
    else
      echo "~ change   $ds encryption: its own key -> the parent's ($(jq -r '.encryption_root' <<<"$plive")), in place; its old key stops working"
      todo+=("inherit|$ds||-|-"); ((++changes)); queued=1
    fi
  fi
  if [[ $owner != - ]]; then
    st=$(call filesystem.stat "/mnt/$ds")
    if [[ "$(jq -r '"\(.uid) \(.gid)"' <<<"$st")" != "$want_ids" ]]; then
      fix+=" owner $(jq -r '"\(.uid):\(.gid)"' <<<"$st") -> $owner (${want_ids/ /:}), top folder only: reown does the files in it;"
    fi
  fi
  if [[ $access != - ]]; then
    d=$(dacl "$ds" "$access") || exit 2
    if [[ $d == posix ]]; then note+=" ! has POSIX ACLs: the access entries ($access) are not set"
    elif [[ -n $d ]]; then fix+=" access $access;"; fi
  fi
  if [[ -n $fix ]]; then
    echo "~ change   $ds $fix$note"; todo+=("fix|$ds||$owner|$access"); ((++changes))
  elif [[ -z $queued ]]; then
    echo "  ok       $ds$note"
  fi
done < "$FILE"

if ((changes == 0)); then echo "TrueNAS datasets match $FILE."; exit 0; fi
if [[ $MODE != --apply ]]; then echo "$changes to change. To do it: scripts/truenas-datasets.sh --apply"; exit 1; fi
for t in "${todo[@]}"; do
  IFS='|' read -r op ds body owner access <<<"$t"
  [[ $op == create ]] && call pool.dataset.create "$body" >/dev/null
  [[ $op == inherit ]] && call pool.dataset.inherit_parent_encryption_properties "$ds" >/dev/null
  [[ $owner == - ]] || chown_ "$ds" "$owner" false
  if [[ $access != - ]]; then
    d=$(dacl "$ds" "$access")
    [[ -z $d || $d == posix ]] || setacl "$ds" "$d" false
  fi
done
if printf '%s\n' "${todo[@]}" | grep -q '^inherit|' || awk -F'\t' '!/^#/ && $2=="key"' "$FILE" | grep -q .; then
  echo "the keys changed: save them again with scripts/truenas-datasets.sh keys (and scripts/key-copies.sh for Vaultwarden and paper)"
fi
echo "applied; checking again:"
exec "$0"
