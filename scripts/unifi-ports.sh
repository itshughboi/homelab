#!/usr/bin/env bash
#   scripts/unifi-ports.sh [--apply]
# Gateway ports 2 and 3: off Provisioning, onto Management as plain access ports (no tagged networks).
# mDNS off on OOB. Port 4 (uplink to the Flex Mini) is NOT touched. Shows the plan; --apply does it.
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted
# (Athena), otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
APPLY=${1:-}
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh; unifi_login "$APPLY"
bye() { unifi_logout; }
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; bye; exit 5; }; }
uc -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
uc -fsS -b "$JAR" "$BASE/api/s/$S/stat/device" > "$D/dev.json"
n=0
mgmt=$(jq -r '.data[] | select(.name == "Management") | ._id' "$D/nets.json")
gw=$(jq -c '.data[] | select(.model == "UXGB") | {_id, port_overrides}' "$D/dev.json")
[[ -n $mgmt && -n $gw ]] || { echo "Management network or gateway not found"; bye; exit 2; }
new=$(jq -c --arg m "$mgmt" '.port_overrides | map(if (.port_idx == 2 or .port_idx == 3) then (del(.excluded_networkconf_ids, .voice_networkconf_id) + {native_networkconf_id: $m, forward: "native", tagged_vlan_mgmt: "block_all"}) else . end)' <<<"$gw")
names() { jq -r --slurpfile n "$D/nets.json" '.[] | select(.port_idx == 2 or .port_idx == 3) | "port \(.port_idx): native \(.native_networkconf_id as $i | $n[0].data[] | select(._id == $i) | .name), tagged \(.tagged_vlan_mgmt)"' <<<"$1" | paste -sd';' -; }
# Network 11 returns "voice_networkconf_id": "" where 10 left the field out: an empty one counts as absent.
if [[ $(jq -S . <<<"$new") == "$(jq -S '.port_overrides | map(if .voice_networkconf_id == "" then del(.voice_networkconf_id) else . end)' <<<"$gw")" ]]; then echo "ok    gateway ports 2 and 3"; else
  echo "set   gateway  $(names "$(jq -c .port_overrides <<<"$gw")")  ->  $(names "$new")"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { uc -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -cn --argjson p "$new" '{port_overrides: $p}')" "$BASE/api/s/$S/rest/device/$(jq -r ._id <<<"$gw")"; ok; }
fi
rec=$(jq -c '.data[] | select(.name == "OOB")' "$D/nets.json")
if [[ $(jq -r '.mdns_enabled' <<<"$rec") == false ]]; then echo "ok    OOB mDNS is off"; else
  echo "off   OOB mDNS"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { uc -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c '.mdns_enabled = false' <<<"$rec")" "$BASE/api/s/$S/rest/networkconf/$(jq -r ._id <<<"$rec")"; ok; }
fi
bye
unifi_finish "$n" "$APPLY"
