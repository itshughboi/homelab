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
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# IGMP snooping: up to Network 10 a field of each network; from Network 11 one site setting
# (rest/setting, key igmp_snooping) with the list of networks it is on, and the field on the network
# always reads false. IGS holds that setting when the controller works the new way.
IGS=
bye() { [[ -n ${UNIFI_FROM_DIR:-} ]] || unifi_logout; }
ok() { jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; bye; exit 5; }; }
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
if [[ -n ${UNIFI_FROM_DIR:-} ]]; then   # tests: plan from a saved dump (scripts/unifi-audit.sh), never writes
  APPLY=; jq 'if type == "array" then {data: .} else . end' "$UNIFI_FROM_DIR/networks.json" > "$D/nets.json"
  [[ -r $UNIFI_FROM_DIR/settings.json ]] && IGS=$(jq -c '(if type == "array" then . else .data end)[] | select(.key == "igmp_snooping" and has("network_ids"))' "$UNIFI_FROM_DIR/settings.json")
else
  unifi_login "$APPLY"
  uc -fsS -b "$JAR" "$BASE/api/s/$S/rest/networkconf" > "$D/nets.json"
  ver=$(uc -fsS -b "$JAR" "$BASE/api/s/$S/stat/sysinfo" | jq -r '.data[0].version // "0"')
  if (( ${ver%%.*} >= 11 )); then
    IGS=$(uc -fsS -b "$JAR" "$BASE/api/s/$S/rest/setting" | jq -c '.data[] | select(.key == "igmp_snooping")')
    [[ -n $IGS ]] || { echo "Network $ver has no igmp_snooping setting: cannot tell where IGMP snooping is on"; bye; exit 4; }
  fi
fi
n=0; : > "$D/seen"; : > "$D/igwant"; : > "$D/igseen"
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
    [[ -n $IGS && $igmp == true ]] && echo "   IGMP snooping for $net is switched on by the next run, once the network exists"
    body=$(jq -c --arg n "$net" --arg a "$pre.100" --arg b "$pre.200" --argjson w "$want" --argjson ig "$([[ -n $IGS ]] && echo true || echo false)" \
      'del(._id, .external_id, .site_id, .firewall_zone_id, .attr_no_delete, .attr_hidden_id) + $w + (if $ig then {igmp_snooping:false} else {} end) + {name:$n, dhcpd_enabled:true, dhcpd_start:$a, dhcpd_stop:$b, dhcpd_dns_enabled:false, dhcpd_dns_1:"", dhcpd_dns_2:""}' <<<"$tpl")
    [[ $APPLY == --apply ]] && { uc -sS -b "$JAR" -o "$D/out.json" -X POST -H 'Content-Type: application/json' -d "$body" "$BASE/api/s/$S/rest/networkconf"; ok
      echo "   next: UNIFI_USER=homelab-api scripts/unifi-firewall.sh create-zone $net $net   and a line for $net in network/unifi/dhcp.tsv"; }
    continue
  fi
  id=$(jq -r ._id <<<"$rec"); echo "$id" >> "$D/igseen"; [[ $igmp == true ]] && echo "$id" >> "$D/igwant"
  have=$(jq -c --arg v "$vlan" --argjson ig "${IGS:-null}" '{ip_subnet, mdns_enabled:(.mdns_enabled // false), igmp_snooping:(if $ig then (($ig.enabled // false) and (._id as $i | ($ig.network_ids // []) | index($i) != null)) else (.igmp_snooping // false) end), network_isolation_enabled:(.network_isolation_enabled // false)} + (if $v == "-" then {} else {vlan, vlan_enabled:(.vlan_enabled // false)} end)' <<<"$rec")
  if [[ $(jq -S . <<<"$want") == "$(jq -S . <<<"$have")" ]]; then echo "ok     $net"; continue; fi
  echo "set    $net: $(jq -c --argjson w "$want" 'with_entries(select(.value != $w[.key]))' <<<"$have")  ->  $(jq -c --argjson h "$have" 'with_entries(select(.value != $h[.key]))' <<<"$want")"; n=$((n + 1))
  if [[ -n $IGS ]]; then   # the network itself only gets the other fields; the IGMP list is written once, below
    [[ $(jq -S 'del(.igmp_snooping)' <<<"$want") == "$(jq -S 'del(.igmp_snooping)' <<<"$have")" ]] && continue
    want=$(jq -c 'del(.igmp_snooping)' <<<"$want")
  fi
  [[ $APPLY == --apply ]] && { uc -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --argjson w "$want" '. + $w' <<<"$rec")" "$BASE/api/s/$S/rest/networkconf/$(jq -r ._id <<<"$rec")"; ok; }
done < "$MAP"
if [[ -n $IGS ]]; then
  # The list after this run: what the file wants, plus networks the file does not name (left alone).
  newset=$(jq -c --rawfile w "$D/igwant" --rawfile s "$D/igseen" '($w | split("\n") | map(select(. != ""))) as $w | ($s | split("\n") | map(select(. != ""))) as $s
    | (if .enabled then (.network_ids // []) else [] end) as $cur | ($cur - $s) + $w | unique' <<<"$IGS")
  if [[ $newset != "$(jq -c 'if .enabled then (.network_ids // []) else [] end | unique' <<<"$IGS")" && $APPLY == --apply ]]; then
    echo "   IGMP snooping: writing the list of networks"
    uc -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' -d "$(jq -c --argjson l "$newset" '. + {network_ids: $l} + (if ($l | length) > 0 then {enabled: true} else {} end)' <<<"$IGS")" "$BASE/api/s/$S/rest/setting/igmp_snooping/$(jq -r ._id <<<"$IGS")"; ok
  fi
fi
jq -r '.data[] | select(.purpose != "wan") | .name' "$D/nets.json" | grep -vxF -f "$D/seen" | sed 's/^/extra  /; s/$/: on the controller, not in the file (left alone)/'
bye
unifi_finish "$n" "$APPLY"
