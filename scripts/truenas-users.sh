#!/usr/bin/env bash
# TrueNAS service users from a reviewed file: storage/truenas/users.tsv (its header says the columns).
# Talks to TrueNAS's own API (midclt) over SSH, like scripts/truenas-nfs.sh.
#
#   scripts/truenas-users.sh          show what is missing or different (reads only)
#   scripts/truenas-users.sh --apply  create the missing groups and users, check again
#   scripts/truenas-users.sh rename OLD NEW [--apply]
#                                     give a service user and its group a new name (same number, so
#                                     the files keep their owner); NEW must be in the file and OLD not;
#                                     without --apply it only says what it would do
#
# A service user owns an app's dataset and never signs in: password disabled, no SMB, shell nologin,
# home /var/empty, no role. Its group has the same name and number.
# Creates missing users and groups; never deletes one. One change to a user that exists: --apply
# turns off its password and SMB (a service user never signs in). Anything else that differs
# (another number, its group's number, a shell, a role) is reported with "!" and left alone.
# Run it before scripts/truenas-datasets.sh, which needs the owners to exist.
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${USERS_FILE:-storage/truenas/users.tsv}
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply|rename) ;; *) sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

# call <method> [arg...]: midclt on TrueNAS. Each argument travels base64-encoded and is decoded
# there, so spaces and JSON quotes never meet a shell.
call() {
  local m=$1 a="" x; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  # -n: never read stdin. The loops below read the file on stdin; ssh would swallow the rest of it.
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $m$a"
}
qs() { jq -cn --arg v "$2" "[[\"$1\", \"=\", \$v]]"; }       # a query filter on a text field
qn() { jq -cn --argjson v "$2" "[[\"$1\", \"=\", \$v]]"; }   # ... on a number

if [[ $MODE == rename ]]; then
  old=${2:-}; new=${3:-}
  [[ -n $old && -n $new ]] || { echo "usage: scripts/truenas-users.sh rename OLD NEW [--apply]"; exit 2; }
  [[ $new =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || { echo "not a username: $new"; exit 2; }
  awk -F'\t' -v n="$new" '!/^#/ && $1 == n {f=1} END {exit !f}' "$FILE" || { echo "$new is not in $FILE: change the file first"; exit 2; }
  ! awk -F'\t' -v n="$old" '!/^#/ && $1 == n {f=1} END {exit !f}' "$FILE" || { echo "$old is still in $FILE: the file must name the user $new only"; exit 2; }
  u=$(call user.query "$(qs username "$old")" | jq -c '.[0] // empty'); [[ -n $u ]] || { echo "no user $old on TrueNAS"; exit 2; }
  [[ -z $(call user.query "$(qs username "$new")" | jq -c '.[0] // empty') ]] || { echo "a user $new exists already"; exit 2; }
  g=$(call group.query "$(qs group "$old")" | jq -c '.[0] // empty'); [[ -n $g ]] || { echo "no group $old on TrueNAS"; exit 2; }
  [[ -z $(call group.query "$(qs group "$new")" | jq -c '.[0] // empty') ]] || { echo "a group $new exists already"; exit 2; }
  echo "~ rename   user $old -> $new (number $(jq -r .uid <<<"$u")), and its group $old -> $new (number $(jq -r .gid <<<"$g")); files keep their owner, their number does not change"
  if [[ ${4:-} != --apply ]]; then echo "To do it: scripts/truenas-users.sh rename $old $new --apply"; exit 1; fi
  call group.update "$(jq -r .id <<<"$g")" "$(jq -cn --arg n "$new" '{name: $n}')" >/dev/null
  call user.update "$(jq -r .id <<<"$u")" "$(jq -cn --arg n "$new" '{username: $n}')" >/dev/null
  echo "renamed; checking again:"
  exec "$0"
fi

changes=0; todo=()
while IFS=$'\t' read -r name num purpose || [[ -n ${name:-} ]]; do
  [[ -z $name || $name == \#* ]] && continue
  [[ $name =~ ^[a-z][a-z0-9_-]{0,30}$ ]] || { echo "$FILE: not a username: $name"; exit 2; }
  [[ $num =~ ^[0-9]+$ ]] || { echo "$FILE: $name: the number is not a number"; exit 2; }
  u=$(call user.query "$(qs username "$name")" | jq -c '.[0] // empty')
  # A new user gets a number from 3000 up; an older one keeps the number its files carry.
  [[ -n $u ]] || ((num >= 3000 && num < 60000)) || { echo "$FILE: $name: a new user's number must be 3000-59999"; exit 2; }
  g=$(call group.query "$(qs group "$name")" | jq -c '.[0] // empty')
  if [[ -n $u ]]; then
    note=$(jq -r --argjson n "$num" '[
        (if .uid != $n then "has number \(.uid), the file says \($n)" else empty end),
        (if .group.bsdgrp_group != null and .group.bsdgrp_group != .username then "its group is \(.group.bsdgrp_group)" else empty end),
        (if .group.bsdgrp_gid != null and .group.bsdgrp_gid != $n then "its group has number \(.group.bsdgrp_gid)" else empty end),
        (if (.shell // "" | test("nologin$")) | not then "has a shell (\(.shell))" else empty end),
        (if ((.roles // []) | length) > 0 then "has a role" else empty end)
      ] | if length > 0 then " ! " + join(", ") + " (not changed)" else "" end' <<<"$u")
    if [[ $(jq -r '.password_disabled != true or .smb == true' <<<"$u") == true ]]; then
      echo "~ change   $name  $(jq -r '[(if .password_disabled != true then "has a password" else empty end), (if .smb == true then "is an SMB user" else empty end)] | join(", ")' <<<"$u") -> no password, no SMB$note"
      todo+=("fix"$'\t'"$(jq -r .id <<<"$u")"$'\t'"$name"); ((++changes))
    else
      echo "  ok       $name$note"
    fi
    continue
  fi
  other=$(call user.query "$(qn uid "$num")" | jq -r '.[0].username // empty')
  [[ -z $other ]] || { echo "$name: number $num belongs to user $other on TrueNAS"; exit 2; }
  if [[ -n $g ]]; then
    [[ $(jq -r .gid <<<"$g") == "$num" ]] || { echo "$name: a group of that name exists with number $(jq -r .gid <<<"$g"), the file says $num"; exit 2; }
  else
    other=$(call group.query "$(qn gid "$num")" | jq -r '.[0].group // empty')
    [[ -z $other ]] || { echo "$name: number $num belongs to group $other on TrueNAS"; exit 2; }
  fi
  echo "+ create   $name  (user and group $num; no password, no SMB, no shell)"
  todo+=("create"$'\t'"$name"$'\t'"$num"$'\t'"$purpose"); ((++changes))
done < "$FILE"

if ((changes == 0)); then echo "TrueNAS service users match $FILE."; exit 0; fi
if [[ $MODE != --apply ]]; then echo "$changes to change. To do it: scripts/truenas-users.sh --apply"; exit 1; fi
for t in "${todo[@]}"; do
  if [[ $t == fix$'\t'* ]]; then
    IFS=$'\t' read -r _ id name <<<"$t"
    call user.update "$id" '{"password_disabled": true, "smb": false}' >/dev/null
    continue
  fi
  IFS=$'\t' read -r _ name num purpose <<<"$t"
  gid=$(call group.query "$(qs group "$name")" | jq -r '.[0].id // empty')
  if [[ -z $gid ]]; then
    call group.create "$(jq -cn --arg n "$name" --argjson g "$num" '{name: $n, gid: $g, smb: false}')" >/dev/null
    gid=$(call group.query "$(qs group "$name")" | jq -r '.[0].id // empty')
    [[ -n $gid ]] || { echo "$name: the group was not created"; exit 2; }
  fi
  call user.create "$(jq -cn --arg n "$name" --arg f "$purpose" --argjson u "$num" --argjson g "$gid" \
    '{username: $n, full_name: $f, uid: $u, group: $g, password_disabled: true, smb: false, shell: "/usr/sbin/nologin", home: "/var/empty"}')" >/dev/null
done
echo "applied; checking again:"
exec "$0"
