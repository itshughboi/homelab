#!/usr/bin/env bash
# Networks (VLAN, gateway address and subnet, mDNS, IGMP snooping, isolation) from network/unifi/networks.tsv.
#   scripts/unifi-networks.sh            show what would change (reads only)
#   scripts/unifi-networks.sh --apply    do it
# A network in the file that the controller does not have is created, as a copy of the settings of
# the network named in TEMPLATE (default: Home) with DHCP .100-.200. A new network still needs its
# own firewall zone (scripts/unifi-firewall.sh create-zone <name> <name>) and a line in dhcp.tsv.
# Networks on the controller that are not in the file are only reported, never removed.
# Changing the VLAN or subnet of a network in use cuts off what is on it: read the plan first.
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted
# (Athena), otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
APPLY=${1:-}; MAP=network/unifi/networks.tsv; TEMPLATE=${TEMPLATE:-Home}
[[ -r $MAP ]] || { echo "cannot read $MAP"; exit 2; }
BASE=https://unifi.hughboi.cc; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
bye() { [[ -n ${UNIFI_FROM_DIR:-} ]] || curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"; }
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; bye; exit 5; }; }
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
if [[ -n ${UNIFI_FROM_DIR:-} ]]; then   # tests: plan from a saved dump (scripts/unifi-audit.sh), never writes
  APPLY=; jq 'if type == "array" then {data: .} else . end' "$UNIFI_FROM_DIR/networks.json" > "$D/nets.json"
else
  unifi_login "$APPLY"
  curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
fi
n=0; : > "$D/seen"
while read -r net vlan subnet mdns igmp iso; do
  [[ -z $net || $net == \#* ]] && continue
  echo "$net" >> "$D/seen"
  want=$(jq -cn --arg s "$subnet" --argjson m "$mdns" --argjson g "$igmp" --argjson i "$iso" --arg v "$vlan" \
    '{ip_subnet:$s, mdns_enabled:$m, igmp_snooping:$g, network_isolation_enabled:$i} + (if $v == "-" then {} else {vlan:($v | tonumber), vlan_enabled:true} end)')
  rec=$(jq -c --arg n "$net" '.data[] | select(.name == $n)' "$D/nets.json")
  if [[ -z $rec ]]; then
    tpl=$(jq -c --arg n "$TEMPLATE" '.data[] | select(.name == $n)' "$D/nets.json")
    [[ -n $tpl ]] || { echo "create $net: no network named \"$TEMPLATE\" to copy the settings from"; bye; exit 4; }
    [[ $vlan != - ]] || { echo "create $net: a new network needs a VLAN number"; bye; exit 4; }
    pre=${subnet%.*}
    echo "create $net: VLAN $vlan, $subnet, DHCP $pre.100-200 (other settings copied from $TEMPLATE)"; n=$((n + 1))
    body=$(jq -c --arg n "$net" --arg a "$pre.100" --arg b "$pre.200" --argjson w "$want" \
      'del(._id, .external_id, .site_id, .firewall_zone_id, .attr_no_delete, .attr_hidden_id) + $w + {name:$n, dhcpd_enabled:true, dhcpd_start:$a, dhcpd_stop:$b, dhcpd_dns_enabled:false, dhcpd_dns_1:"", dhcpd_dns_2:""}' <<<"$tpl")
    [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X POST -H 'Content-Type: application/json' -d "$body" "$BASE/api/s/$S/rest/networkconf"; ok
      echo "   next: UNIFI_USER=homelab-api scripts/unifi-firewall.sh create-zone $net $net   and a line for $net in network/unifi/dhcp.tsv"; }
    continue
  fi
  have=$(jq -c --arg v "$vlan" '{ip_subnet, mdns_enabled:(.mdns_enabled // false), igmp_snooping:(.igmp_snooping // false), network_isolation_enabled:(.network_isolation_enabled // false)} + (if $v == "-" then {} else {vlan, vlan_enabled:(.vlan_enabled // false)} end)' <<<"$rec")
  if [[ $(jq -S . <<<"$want") == $(jq -S . <<<"$have") ]]; then echo "ok     $net"; continue; fi
  echo "set    $net: $(jq -c --argjson w "$want" 'with_entries(select(.value != $w[.key]))' <<<"$have")  ->  $(jq -c --argjson h "$have" 'with_entries(select(.value != $h[.key]))' <<<"$want")"; n=$((n + 1))
  [[ $APPLY == --apply ]] && { curl -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --argjson w "$want" '. + $w' <<<"$rec")" "$BASE/api/s/$S/rest/networkconf/$(jq -r ._id <<<"$rec")"; ok; }
done < "$MAP"
jq -r '.data[] | select(.purpose != "wan") | .name' "$D/nets.json" | grep -vxF -f "$D/seen" | sed 's/^/extra  /; s/$/: on the controller, not in the file (left alone)/'
bye
unifi_finish "$n" "$APPLY"
