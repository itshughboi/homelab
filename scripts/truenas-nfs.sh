#!/usr/bin/env bash
# TrueNAS's NFS shares from a reviewed file: who may mount each share, and who its clients act as.
# The file is storage/truenas/nfs-shares.tsv (another file: NFS_FILE=<file>); its header says the
# columns. Talks to TrueNAS's own API (midclt) over SSH, as a Full Admin user with a key.
#
#   scripts/truenas-nfs.sh            show what would change (reads only)
#   scripts/truenas-nfs.sh --apply    do it, then check again
#   scripts/truenas-nfs.sh export     print the live shares in the file's format
#
# Removing a share (state absent) removes the export only: the dataset and its data stay, and so
# does an SMB share of the same folder. A live share that is not in the file is reported and left
# alone. Manages the mappings (user and group) and the host and network limits; read-only and the rest are left as
# they are.
# Exit code without --apply: 0 nothing to change, 1 TrueNAS differs from the file, 2 an error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq and base64.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
FILE=${NFS_FILE:-storage/truenas/nfs-shares.tsv}
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
MODE=${1:-}
case $MODE in ""|--apply|export) ;; *) sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in ssh jq base64; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done

# call <method> [arg...]: midclt on TrueNAS. Each argument travels base64-encoded and is decoded
# there, so paths with spaces and JSON quotes never meet a shell.
call() {
  local m=$1 a="" x; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  ssh -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $m$a"
}
# The live shares, one JSON object each, in the file's terms. A mapping is "user" or "user:group".
LIVE_JQ='def who(u; g): (u // "") as $u | (g // "") as $g
    | if $u == "" then "-" elif $g == "" then $u else "\($u):\($g)" end;
  [.[] | {id, path,
  mapall: who(.mapall_user; .mapall_group),
  maproot: who(.maproot_user; .maproot_group),
  hosts: ((.hosts // []) | join(",") | if . == "" then "-" else . end),
  networks: ((.networks // []) | join(",") | if . == "" then "-" else . end)}]'
live=$(call sharing.nfs.query | jq -c "$LIVE_JQ") || { echo "could not read the NFS shares from $TUSER@$HOST"; exit 2; }

if [[ $MODE == export ]]; then
  jq -r '.[] | ["present", .path, .mapall, .maproot, .hosts, .networks] | @tsv' <<<"$live"
  exit 0
fi
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }

spec() {  # spec <path> <mapall> <maproot> <hosts> <networks>: the API's fields
  jq -cn --arg p "$1" --arg ma "$2" --arg mr "$3" --arg h "$4" --arg n "$5" '
    def user(x): if x == "-" then null else (x | split(":")[0]) end;
    def group(x): if x == "-" then null else (x | split(":")[1] // null) end;
    {path: $p,
    mapall_user: user($ma), mapall_group: group($ma), maproot_user: user($mr), maproot_group: group($mr),
    hosts: (if $h == "-" then [] else ($h | split(",")) end), networks: (if $n == "-" then [] else ($n | split(",")) end)}'
}
changes=0; todo=(); seen=()
while IFS=$'\t' read -r state path mapall maproot hosts networks || [[ -n ${state:-} ]]; do
  [[ -z $state || $state == \#* ]] && continue
  [[ $state == present || $state == absent ]] || { echo "$FILE: state must be present or absent: $state"; exit 2; }
  [[ $path == /mnt/* ]] || { echo "$FILE: path must start with /mnt/: $path"; exit 2; }
  if [[ $state == present && $mapall != - && $maproot != - ]]; then echo "$FILE: $path: mapall and maproot can't both be set"; exit 2; fi
  seen+=("$path")
  cur=$(jq -c --arg p "$path" 'first(.[] | select(.path == $p)) // empty' <<<"$live")
  if [[ $state == absent ]]; then
    if [[ -n $cur ]]; then
      echo "- remove export  $path  (data and SMB share stay)"; todo+=("delete|$(jq -r .id <<<"$cur")|"); ((++changes))
    else echo "  ok (absent)    $path"; fi
    continue
  fi
  want=$(jq -cn --arg ma "$mapall" --arg mr "$maproot" --arg h "$hosts" --arg n "$networks" '{mapall: $ma, maproot: $mr, hosts: $h, networks: $n}')
  if [[ -z $cur ]]; then
    echo "+ create         $path  $want"; todo+=("create||$(spec "$path" "$mapall" "$maproot" "$hosts" "$networks")"); ((++changes))
    continue
  fi
  diff=$(jq -rn --argjson w "$want" --argjson c "$cur" '[$w | keys[] as $k | select($w[$k] != $c[$k]) | "\($k): \($c[$k]) -> \($w[$k])"] | join("; ")')
  if [[ -n $diff ]]; then
    echo "~ change         $path  $diff"; todo+=("update|$(jq -r .id <<<"$cur")|$(spec "$path" "$mapall" "$maproot" "$hosts" "$networks")"); ((++changes))
  else echo "  ok             $path"; fi
done < "$FILE"
extra=$(jq -r --args '.[] | select(.path as $p | $ARGS.positional | index($p) | not) | .path' "${seen[@]}" <<<"$live")
[[ -z $extra ]] || while IFS= read -r p; do echo "? not in the file, left alone: $p"; done <<<"$extra"

if ((changes == 0)); then echo "TrueNAS NFS matches $FILE."; exit 0; fi
if [[ $MODE != --apply ]]; then echo "$changes to change. To do it: scripts/truenas-nfs.sh --apply"; exit 1; fi
for t in "${todo[@]}"; do
  IFS='|' read -r op id body <<<"$t"
  case $op in
    delete) call sharing.nfs.delete "$id" >/dev/null ;;
    update) call sharing.nfs.update "$id" "$body" >/dev/null ;;
    create) call sharing.nfs.create "$body" >/dev/null ;;
  esac
done
echo "applied; checking again:"
exec "$0"
