#!/usr/bin/env bash
# DHCP pool and DNS servers per network, from network/unifi/dhcp.tsv, and three unused features off
# (Teleport, Site Magic VPN, the guest portal). Shows the plan; --apply does it.
#   scripts/unifi-dhcp.sh            show what would change (reads only)
#   scripts/unifi-dhcp.sh --apply    do it
# Networks not in the file are left alone (Storage: DHCP off; WireGuard: UniFi manages its pool).
# The controller wants the whole network object back, not just the changed fields: a partial
# update answers api.err.MissingIPAddress.
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted
# (Athena), otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
APPLY=${1:-}; MAP=network/unifi/dhcp.tsv
[[ -r $MAP ]] || { echo "cannot read $MAP"; exit 2; }
BASE=https://unifi.hughboi.cc; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh; unifi_login "$APPLY"
bye() { curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"; }
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; bye; exit 5; }; }
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/setting" > "$D/set.json"
n=0
while read -r net start stop dns1 dns2; do
  [[ -z $net || $net == \#* ]] && continue
  rec=$(jq -c --arg n "$net" '.data[] | select(.name == $n)' "$D/nets.json")
  [[ -n $rec ]] || { echo "skip  $net: no such network"; continue; }
  want=$(jq -cn --arg a "$start" --arg b "$stop" --arg d1 "$dns1" --arg d2 "${dns2:-}" \
    '{dhcpd_enabled:true, dhcpd_start:$a, dhcpd_stop:$b, dhcpd_dns_enabled:true, dhcpd_dns_1:$d1, dhcpd_dns_2:$d2}')
  have=$(jq -c '{dhcpd_enabled, dhcpd_start, dhcpd_stop, dhcpd_dns_enabled, dhcpd_dns_1:(.dhcpd_dns_1 // ""), dhcpd_dns_2:(.dhcpd_dns_2 // "")}' <<<"$rec")
  if [[ $(jq -S . <<<"$want") == $(jq -S . <<<"$have") ]]; then echo "ok    $net"; continue; fi
  echo "set   $net: $(jq -r '"\(.dhcpd_start)-\(.dhcpd_stop | split(".")[3])  dns \(.dhcpd_dns_1) \(.dhcpd_dns_2)"' <<<"$have")  ->  $(jq -r '"\(.dhcpd_start)-\(.dhcpd_stop | split(".")[3])  dns \(.dhcpd_dns_1) \(.dhcpd_dns_2)"' <<<"$want")"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --argjson w "$want" '. + $w' <<<"$rec")" "$BASE/api/s/$S/rest/networkconf/$(jq -r ._id <<<"$rec")"; ok; }
done < "$MAP"
while read -r key field label; do
  rec=$(jq -c --arg k "$key" '.data[] | select(.key == $k)' "$D/set.json")
  [[ -n $rec ]] || { echo "skip  $label: setting not found"; continue; }
  [[ $(jq -r --arg f "$field" '.[$f]' <<<"$rec") == false ]] && { echo "ok    $label is off"; continue; }
  echo "off   $label"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --arg f "$field" '.[$f] = false' <<<"$rec")" "$BASE/api/s/$S/rest/setting/$key/$(jq -r ._id <<<"$rec")"; ok; }
done <<EOF2
teleport enabled Teleport
magic_site_to_site_vpn enabled Site-Magic-VPN
guest_access portal_enabled Guest-portal
EOF2
bye
unifi_finish "$n" "$APPLY"
