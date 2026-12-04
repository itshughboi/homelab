#!/usr/bin/env bash
# UniFi's client list from a reviewed file: names, fixed IPs, and old devices to forget.
# Lines (tab-separated, # = comment):
#   forget<TAB>mac
#   name<TAB>mac<TAB>new name[<TAB>fixed ip<TAB>network name]
# A name line for a MAC UniFi has never seen creates the client entry with its name and fixed IP,
# so a new VM is named and reserved before it first connects. A forget line waits while that MAC
# is still connected, and forgets it once the device is gone.
#   scripts/unifi-clients.sh            show what would change (reads only)
#   scripts/unifi-clients.sh --apply    do it
# The file is network/unifi/clients.tsv (another file: CLIENTS=<file> scripts/unifi-clients.sh).
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted
# (Athena), otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
MAP=${CLIENTS:-network/unifi/clients.tsv}; APPLY=${1:-}
[[ -r $MAP ]] || { echo "cannot read $MAP"; exit 2; }
BASE=https://unifi.hughboi.cc; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh; unifi_login "$APPLY"
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/user" > "$D/users.json"
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
curl -fsS -b "$JAR" "$BASE/api/s/$S/stat/sta" > "$D/online.json"
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 300 "$D/out.json")"; curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"; exit 5; }; }
n=0
while IFS=$'\t' read -r act mac name ip net; do
  [[ -z $act || $act == \#* ]] && continue
  mac=$(tr 'A-Z' 'a-z' <<<"$mac")
  rec=$(jq -c --arg m "$mac" '.data[] | select(.mac == $m)' "$D/users.json")
  if [[ -z $rec ]]; then
    [[ $act == forget ]] && { echo "skip   $mac: not in the client list (already gone)"; continue; }
    # Never seen: create the entry now, with its name and fixed IP.
    body=$(jq -cn --arg m "$mac" --arg n "$name" '{mac:$m, name:$n}')
    if [[ -n ${ip:-} ]]; then
      nid=$(jq -r --arg n "$net" '.data[] | select(.name == $n) | ._id' "$D/nets.json")
      [[ -n $nid ]] || { echo "no network named \"$net\" for $mac"; exit 4; }
      body=$(jq -c --arg ip "$ip" --arg nid "$nid" '. + {use_fixedip:true, fixed_ip:$ip, network_id:$nid}' <<<"$body")
    fi
    echo "add    $mac  $name${ip:+  (fixed $ip)}"; n=$((n + 1))
    [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X POST -H 'Content-Type: application/json' -d "$body" "$BASE/api/s/$S/rest/user"; ok; }
    continue
  fi
  cur=$(jq -r '.name // "(no name)"' <<<"$rec"); id=$(jq -r ._id <<<"$rec")
  if [[ $act == forget ]] && jq -e --arg m "$mac" 'any(.data[]; .mac == $m)' "$D/online.json" >/dev/null; then
    echo "wait   $mac  $cur: still connected; forgotten on a run after it is gone"
    continue
  fi
  if [[ $act == forget ]]; then
    echo "forget $mac  $cur"; n=$((n + 1))
    [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -H 'Content-Type: application/json' -d "$(jq -cn --arg m "$mac" '{cmd:"forget-sta", macs:[$m]}')" "$BASE/api/s/$S/cmd/stamgr"; ok; }
  elif [[ $act == name ]]; then
    body=$(jq -cn --arg n "$name" '{name:$n}')
    if [[ -n ${ip:-} ]]; then
      nid=$(jq -r --arg n "$net" '.data[] | select(.name == $n) | ._id' "$D/nets.json")
      [[ -n $nid ]] || { echo "no network named \"$net\" for $mac"; exit 4; }
      body=$(jq -c --arg ip "$ip" --arg nid "$nid" '. + {use_fixedip:true, fixed_ip:$ip, network_id:$nid}' <<<"$body")
    fi
    same=$(jq -r --arg n "$name" --arg ip "${ip:-}" 'if .name == $n and ($ip == "" or (.use_fixedip == true and .fixed_ip == $ip)) then "y" else "n" end' <<<"$rec")
    [[ $same == y ]] && { echo "ok     $mac  $cur"; continue; }
    echo "name   $mac  $cur  ->  $name${ip:+  (fixed $ip)}"; n=$((n + 1))
    [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$body" "$BASE/api/s/$S/rest/user/$id"; ok; }
  fi
done < "$MAP"
curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"
unifi_finish "$n" "$APPLY"
