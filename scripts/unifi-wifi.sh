#!/usr/bin/env bash
# Wi-Fi networks from network/unifi/wifi.tsv: which network each one is on, on or off, speed limit.
#   scripts/unifi-wifi.sh            show what would change (reads only)
#   scripts/unifi-wifi.sh --apply    do it
# Only existing Wi-Fi networks are changed. A new one is created in the UI, because its password is
# a secret and is not kept in git; after that, add its line to the file. Renaming is done in the UI too.
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted
# (Athena), otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
APPLY=${1:-}; MAP=network/unifi/wifi.tsv
[[ -r $MAP ]] || { echo "cannot read $MAP"; exit 2; }
BASE=https://unifi.hughboi.cc; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
bye() { [[ -n ${UNIFI_FROM_DIR:-} ]] || curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"; }
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; bye; exit 5; }; }
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
if [[ -n ${UNIFI_FROM_DIR:-} ]]; then   # tests: plan from a saved dump (scripts/unifi-audit.sh), never writes
  APPLY=
  for f in networks:nets wlans:wlans user-groups:groups; do jq 'if type == "array" then {data: .} else . end' "$UNIFI_FROM_DIR/${f%%:*}.json" > "$D/${f##*:}.json"; done
else
  unifi_login "$APPLY"
  curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
  curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/wlanconf" > "$D/wlans.json"
  curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/usergroup" > "$D/groups.json"
fi
n=0; : > "$D/seen"
while read -r ssid net on limit; do
  [[ -z $ssid || $ssid == \#* ]] && continue
  echo "$ssid" >> "$D/seen"
  rec=$(jq -c --arg n "$ssid" '.data[] | select(.name == $n)' "$D/wlans.json")
  [[ -n $rec ]] || { echo "missing $ssid: not on the controller. Create it in the UI (its password is not kept in git)"; continue; }
  nid=$(jq -r --arg n "$net" '.data[] | select(.name == $n) | ._id' "$D/nets.json")
  gid=$(jq -r --arg n "$limit" '.data[] | select(.name == $n) | ._id' "$D/groups.json")
  [[ -n $nid ]] || { echo "$ssid: no network named \"$net\""; bye; exit 4; }
  [[ -n $gid ]] || { echo "$ssid: no speed limit named \"$limit\""; bye; exit 4; }
  [[ $on == on || $on == off ]] || { echo "$ssid: third column must be on or off"; bye; exit 4; }
  want=$(jq -cn --arg n "$nid" --arg g "$gid" --arg o "$on" '{networkconf_id:$n, usergroup_id:$g, enabled:($o == "on")}')
  have=$(jq -c '{networkconf_id, usergroup_id, enabled}' <<<"$rec")
  if [[ $(jq -S . <<<"$want") == $(jq -S . <<<"$have") ]]; then echo "ok     $ssid"; continue; fi
  was=$(jq -r --slurpfile nn "$D/nets.json" --slurpfile gg "$D/groups.json" '. as $h | "\($nn[0].data[] | select(._id == $h.networkconf_id) | .name) \(if $h.enabled then "on" else "off" end) \($gg[0].data[] | select(._id == $h.usergroup_id) | .name)"' <<<"$have")
  echo "set    $ssid: $was  ->  $net $on $limit"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --argjson w "$want" '. + $w' <<<"$rec")" "$BASE/api/s/$S/rest/wlanconf/$(jq -r ._id <<<"$rec")"; ok; }
done < "$MAP"
jq -r '.data[].name' "$D/wlans.json" | grep -vxF -f "$D/seen" | sed 's/^/extra  /; s/$/: on the controller, not in the file (left alone)/'
bye
unifi_finish "$n" "$APPLY"
