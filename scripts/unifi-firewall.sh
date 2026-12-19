#!/usr/bin/env bash
# UniFi firewall as a file in git: network/unifi/firewall.yaml (zone-based firewall, Network 9+).
#
#   scripts/unifi-firewall.sh export   rewrite network/unifi/firewall.yaml from the live controller
#   scripts/unifi-firewall.sh diff     compare the live controller with the file; exit 1 when they differ
#   scripts/unifi-firewall.sh rename-zone <old> <new>   rename a firewall zone (the UI can't); needs an
#   scripts/unifi-firewall.sh create-zone <name> [network ...]   create a zone and put the named
#                                      networks in it (they leave the zone they were in)
#   scripts/unifi-firewall.sh rename-policies <file>   rename policies: one "old name<TAB>new name"
#                                      per line; stops at the first failure
#   scripts/unifi-firewall.sh apply [--apply]   make the controller match the policies in the file:
#                                      shows the plan (reads only); with --apply it updates policies
#                                      that differ and creates the ones that are missing
#   scripts/unifi-firewall.sh delete-policy <name> [--apply]   delete a policy that is on the controller
#                                      but not in the file (what apply lists as "extra"): shows it
#                                      (reads only); with --apply it deletes it and checks it is gone
#                                      The commands that write to the controller need an admin login:
#                                      UNIFI_USER=homelab-api, the password is asked for
#
# export and diff are read-only on the controller (GET requests). It owns the custom policies and the port/address groups;
# zones and their networks are listed for reference, the built-in policies are left out.
# "Match opposite" (to_match_opposite_ips / _ports: true) inverts the address or port list: the
# DNS block rules use it for "port 53/853 to anything except Quad9".
# Login, first that works: UNIFI_USER + UNIFI_PASS in the environment; UNIFI_USER alone (asks for its
# password); the view-only account in network/unifi/poller-secrets.sops.yaml (where the age key
# is, so on Athena); a prompt.
# Needs curl and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE=network/unifi/firewall.yaml
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; SITE=${UNIFI_SITE:-default}
cmd=${1:-}; [[ $cmd == export || $cmd == diff || $cmd == rename-zone || $cmd == create-zone || $cmd == rename-policies || $cmd == apply || $cmd == delete-policy ]] || { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
WRITE=${2:-}
if [[ $cmd == delete-policy ]]; then
  NAME=${2:?delete-policy <name> [--apply]}; WRITE=${3:-}
  [[ -f $FILE ]] || { echo "$FILE does not exist yet: run export first" >&2; exit 2; }
  # A policy the file has would come back with the next apply: it leaves the file first.
  if grep -qxF -- "  - name: $(jq -cn --arg n "$NAME" '$n')" "$FILE"; then
    echo "\"$NAME\" is in $FILE: apply would create it again. Take it out of the file first (its own commit), then delete it here." >&2; exit 4
  fi
fi
if [[ ($cmd == apply || $cmd == delete-policy) && $WRITE == --apply ]]; then
  : "${UNIFI_USER:?$cmd --apply writes to the controller: set UNIFI_USER to an admin account (homelab-api)}"
  [[ -n ${UNIFI_PASS:-} ]] || { printf 'Password for %s: ' "$UNIFI_USER" >&2; read -rs UNIFI_PASS; echo >&2; }
fi
if [[ $cmd == rename-zone || $cmd == create-zone || $cmd == rename-policies ]]; then
  if [[ $cmd == rename-zone ]]; then OLD=${2:?rename-zone <old> <new>}; NEW=${3:?rename-zone <old> <new>}
  elif [[ $cmd == rename-policies ]]; then MAP=$(cd "$OLDPWD" 2>/dev/null; realpath "${2:?rename-policies <file>}" 2>/dev/null || echo "$2"); [[ -r $MAP ]] || { echo "can't read $MAP" >&2; exit 2; }
  else NEW=${2:?create-zone <name> [network ...]}; NETS=("${@:3}"); fi
  : "${UNIFI_USER:?$cmd writes to the controller: set UNIFI_USER to an admin account (homelab-api)}"
  [[ -n ${UNIFI_PASS:-} ]] || { printf 'Password for %s: ' "$UNIFI_USER" >&2; read -rs UNIFI_PASS; echo >&2; }
fi

D=${UNIFI_FROM_DIR:-}   # tests: render from saved JSON (policies/zones/groups/networks.json) instead of the controller
if [[ -z $D ]]; then
  D=$(mktemp -d); JAR=$D/cookies; trap 'rm -rf "$D"' EXIT
  U=${UNIFI_USER:-}; P=${UNIFI_PASS:-}
  # A named account without a password (UNIFI_USER=homelab-api) means "ask me": the stored logins are skipped.
  if [[ -z $P && -n $U ]]; then printf 'Password for %s: ' "$U" >&2; read -rs P; echo >&2
  elif [[ -z $P ]] && env=$(sops -d --output-type json network/unifi/poller-secrets.sops.yaml 2>/dev/null); then
    U=$(jq -r .unifi_poller_user <<<"$env"); P=$(jq -r .unifi_poller_password <<<"$env")
  elif [[ -z $P ]]; then
    printf 'UniFi username (a local account): ' >&2; read -r U
    printf 'Password: ' >&2; read -rs P; echo >&2
  fi
  unset env
  # shellcheck source=scripts/unifi-login.sh
  . scripts/unifi-login.sh
  unifi_session "$U" "$P" || exit 3
  unset U P
  get() { uc -fsS -b "$JAR" "$BASE$2" > "$D/$1.json"; }
  get networks "/api/s/$SITE/rest/networkconf"
  get groups   "/api/s/$SITE/rest/firewallgroup"
  get zones    "/v2/api/site/$SITE/firewall/zone"
  if [[ $cmd == rename-zone ]]; then
    # Only _id + name + network_ids go back: the API rejects the read-only fields a GET returns
    # (attr_no_edit, ...) and answers 500 "The given id must not be null" without _id in the body. Policies reference the zone by id, so every rule follows the rename.
    zone=$(jq -c --arg o "$OLD" '[.[] | select(.name == $o)] | if length == 1 then .[0] else empty end' "$D/zones.json")
    [[ -n $zone ]] || { echo "no zone named \"$OLD\" (zones: $(jq -r '[.[].name] | join(", ")' "$D/zones.json"))" >&2; exit 4; }
    id=$(jq -r ._id <<<"$zone")
    code=$(uc -sS -o "$D/put.json" -w '%{http_code}' -b "$JAR" -X PUT -H 'Content-Type: application/json' \
      -d "$(jq -c --arg n "$NEW" '{_id, name: $n, network_ids: (.network_ids // [])}' <<<"$zone")" "$BASE/v2/api/site/$SITE/firewall/zone/$id")
    unifi_logout
    [[ $code == 200 ]] || { echo "rename failed (HTTP $code): $(head -c 300 "$D/put.json")" >&2; exit 5; }
    echo "zone \"$OLD\" is now \"$NEW\". Run: scripts/unifi-firewall.sh export"
    exit 0
  fi
  if [[ $cmd == create-zone ]]; then
    jq -e --arg n "$NEW" 'any(.[]; .name == $n) | not' "$D/zones.json" >/dev/null || { echo "a zone named \"$NEW\" already exists" >&2; exit 4; }
    ids='[]'
    for net in ${NETS[@]+"${NETS[@]}"}; do
      nid=$(jq -r --arg n "$net" '.data[] | select(.name == $n) | ._id' "$D/networks.json")
      [[ -n $nid ]] || { echo "no network named \"$net\" (networks: $(jq -r '[.data[].name] | join(", ")' "$D/networks.json"))" >&2; exit 4; }
      ids=$(jq -c --arg i "$nid" '. + [$i]' <<<"$ids")
    done
    code=$(uc -sS -o "$D/post.json" -w '%{http_code}' -b "$JAR" -X POST -H 'Content-Type: application/json' \
      -d "$(jq -cn --arg n "$NEW" --argjson ids "$ids" '{name: $n, network_ids: $ids}')" "$BASE/v2/api/site/$SITE/firewall/zone")
    unifi_logout
    [[ $code == 200 || $code == 201 ]] || { echo "create failed (HTTP $code): $(head -c 300 "$D/post.json")" >&2; exit 5; }
    echo "zone \"$NEW\" created${NETS[*]:+ with: ${NETS[*]}}. Run: scripts/unifi-firewall.sh export"
    exit 0
  fi
  get policies "/v2/api/site/$SITE/firewall-policies"
  if [[ $cmd == rename-policies ]]; then
    # Each policy goes back as the controller returned it, only the name changed.
    n=0
    while IFS=$'\t' read -r old new; do
      [[ -z $old || $old == \#* ]] && continue
      [[ $old == "$new" ]] && continue
      pol=$(jq -c --arg o "$old" '[.[] | select(.name == $o and (.predefined | not))] | if length == 1 then .[0] else empty end' "$D/policies.json")
      [[ -n $pol ]] || { echo "skip: no single policy named \"$old\" (already renamed?)"; continue; }
      id=$(jq -r ._id <<<"$pol")
      code=$(uc -sS -o "$D/put.json" -w '%{http_code}' -b "$JAR" -X PUT -H 'Content-Type: application/json' \
        -d "$(jq -c --arg n "$new" '.name = $n' <<<"$pol")" "$BASE/v2/api/site/$SITE/firewall-policies/$id")
      [[ $code == 200 ]] || { echo "rename of \"$old\" failed (HTTP $code): $(head -c 300 "$D/put.json")" >&2; unifi_logout; exit 5; }
      echo "ok: $old  ->  $new"; n=$((n + 1))
    done < "$MAP"
    unifi_logout
    echo "$n renamed. Run: scripts/unifi-firewall.sh export"
    exit 0
  fi
  [[ $cmd == apply || $cmd == delete-policy ]] || unifi_logout
fi

# One deterministic rendering, so "diff" is a plain text diff. Values are JSON-quoted (valid YAML).
# A policy field is written only when it differs from the UI default; anything this script has no
# name for lands under "other", so nothing is dropped silently.
render() {
  jq -r --slurpfile z "$D/zones.json" --slurpfile g "$D/groups.json" --slurpfile n "$D/networks.json" '
    ($z[0] | map({(._id): .name}) | add) as $Z
    | ($g[0].data | map({(._id): .name}) | add // {}) as $G
    | ($n[0].data | map({(._id): .name}) | add) as $N
    | def side($p):
        [ "    \($p): \($Z[.zone_id] | tojson)" ]
        + (if .matching_target == "IP" then ["    \($p)_ips: \(.ips | tojson)"]
           elif .matching_target == "NETWORK" then ["    \($p)_networks: \((.network_ids // []) | map($N[.]) | tojson)"]
           elif .matching_target == "ANY" then []
           else ["    \($p)_target: \(del(.zone_id) | tojson)"] end)
        + (if .port_matching_type == "OBJECT" then ["    \($p)_port_group: \($G[.port_group_id] | tojson)"]
           elif .port_matching_type == "SPECIFIC" then ["    \($p)_ports: \(.port | tojson)"]
           else [] end)
        + ([to_entries[] | select((.key | startswith("match_")) and .value == true) | "    \($p)_\(.key): true"]);
      def other:
        { connection_state_type: "ALL", connection_states: [], icmp_typename: "ANY", icmp_v6_typename: "ANY",
          ip_version: "BOTH", match_ip_sec: false, match_opposite_protocol: false, schedule: {mode: "ALWAYS"} } as $dflt
        | . as $p | [$dflt | to_entries[] | select($p[.key] != null and $p[.key] != .value) | {(.key): $p[.key]}] | add;
      [ "# UniFi zone-based firewall. Edit a policy here (or add one), then: scripts/unifi-firewall.sh apply (plan),",
        "# apply --apply (write), export (refresh this file). \"diff\" shows where the controller and this file",
        "# disagree. Built-in policies are not listed. \"why\" is the rule description in UniFi. Keep values quoted as they are.",
        "",
        "zones:   # reference only: which networks are in which zone" ]
      + [$z[0] | sort_by(.name)[] | select((.network_ids | length) > 0) | "  \(.name | tojson): \(.network_ids | map($N[.]) | sort | tojson)"]
      + ["", "networks:   # reference only"]
      + [$n[0].data | sort_by(.vlan // 0)[] | select(.purpose != "wan")
         | "  \(.name | tojson): {vlan: \(.vlan // 1), subnet: \(.ip_subnet | tojson)}"]
      + ["", "groups:"]
      + [$g[0].data | sort_by(.name)[] | "  \(.name | tojson): {type: \(.group_type | tojson), members: \(.group_members | tojson)}"]
      + ["", "policies:   # sorted by source zone, destination zone, order"]
      + [ [.[] | select(.predefined | not)] | sort_by($Z[.source.zone_id], $Z[.destination.zone_id], .index, .name)[]
          | ( ["  - name: \(.name | tojson)", "    action: \(.action | ascii_downcase)"]
              + (.source | side("from")) + (.destination | side("to"))
              + (if .protocol != "all" then ["    protocol: \(.protocol | tojson)"] else [] end)
              + ["    order: \(.index)", "    allow_return: \(.create_allow_respond)"]
              + (if .enabled then [] else ["    enabled: false"] end)
              + (if .logging then ["    logging: true"] else [] end)
              + (other as $o | if $o then ["    other: \($o | tojson)"] else [] end)
              + ["    why: \((.description // "") | tojson)"] ) | join("\n") ]
      | join("\n")' "$D/policies.json"
}

# apply: what has to change on the controller so its custom policies match the file. Output: a JSON
# list of {op: "update"|"create"|"extra", name, id, changed, body}. An existing policy is sent back
# as the controller returned it with the file's fields put in (the shape "rename-policies" proved);
# a new one is built in the same shape. "order" is not written: the controller numbers policies
# itself. Policies on the controller that are not in the file are only reported ("extra").
plan() {
  awk '/^policies:/ {p = 1; next} p' "$FILE" | jq -Rn --slurpfile z "$D/zones.json" --slurpfile n "$D/networks.json" --slurpfile live "$D/policies.json" '
    ["name","action","from","from_ips","from_networks","from_ports","from_match_opposite_ips","from_match_opposite_ports","to","to_ips","to_networks","to_ports","to_match_opposite_ips","to_match_opposite_ports","protocol","order","allow_return","enabled","logging","other","why"] as $known
    | ($z[0] | map({(.name): ._id}) | add) as $Z
    | ($n[0].data | map({(.name): ._id}) | add) as $N
    | [$live[0][] | select(.predefined | not)] as $L
    | { connection_state_type: "ALL", connection_states: [], icmp_typename: "ANY", icmp_v6_typename: "ANY",
        ip_version: "BOTH", match_ip_sec: false, match_opposite_protocol: false, schedule: {mode: "ALWAYS"} } as $dflt
    | def val: . as $v | try fromjson catch $v;
      def side($f; $p; $old):
        ($f[$p] // error("policy \"\($f.name)\": \($p) is missing")) as $zn
        | ($Z[$zn] // error("policy \"\($f.name)\": no zone named \"\($zn)\"")) as $zid
        | (($old // {match_opposite_ports: false})
           | del(.zone_id, .matching_target, .matching_target_type, .ips, .network_ids, .match_opposite_ips, .match_opposite_networks, .match_mac, .port, .port_matching_type, .port_group_id))
        + {zone_id: $zid}
        + (if $f[$p + "_ips"] then {matching_target: "IP", matching_target_type: "SPECIFIC", ips: $f[$p + "_ips"], match_opposite_ips: ($f[$p + "_match_opposite_ips"] // false)}
           elif $f[$p + "_networks"] then {matching_target: "NETWORK", match_mac: false, match_opposite_networks: false,
                  network_ids: [$f[$p + "_networks"][] | . as $nn | ($N[$nn] // error("policy \"\($f.name)\": no network named \"\($nn)\""))]}
           else {matching_target: "ANY"} end)
        + (if $f[$p + "_ports"] then {port_matching_type: "SPECIFIC", port: ($f[$p + "_ports"] | tostring), match_opposite_ports: ($f[$p + "_match_opposite_ports"] // false)}
           else {port_matching_type: "ANY", match_opposite_ports: false} end);
      def want($f; $old):
        (($old // {predefined: false}) + $dflt + ($f.other // {}))
        + { name: $f.name, action: ($f.action | ascii_upcase), enabled: (if $f.enabled == false then false else true end),
            description: ($f.why // ""), create_allow_respond: ($f.allow_return // false), logging: ($f.logging // false),
            protocol: ($f.protocol // "all"), source: side($f; "from"; $old.source), destination: side($f; "to"; $old.destination) };
      [inputs | select(test("^\\s*(#.*)?$") | not)] as $lines
    | (reduce $lines[] as $l ([];
        if ($l | test("^  - name: ")) then . + [{name: ($l | sub("^  - name: "; "") | val)}]
        elif ($l | test("^    [a-z_0-9]+: ")) then ($l | capture("^    (?<k>[a-z_0-9]+): (?<v>.*)$")) as $kv | .[length - 1][$kv.k] = ($kv.v | val)
        else error("cannot read this line of the file: \($l)") end)) as $F
    | ($F | map(.name) | group_by(.) | map(select(length > 1) | .[0])) as $dup
    | if ($dup | length) > 0 then error("policy names used more than once in the file: \($dup | join(", "))") else . end
    | [ $F[] as $f
        | ([$f | keys[] | select(. as $k | $known | index($k) | not)]) as $bad
        | if ($bad | length) > 0 then error("policy \"\($f.name)\": apply cannot write \($bad | join(", ")) yet; change that one in the UI and run export") else . end
        | [$L[] | select(.name == $f.name)] as $m
        | if ($m | length) > 1 then error("the controller has \($m | length) policies named \"\($f.name)\"")
          elif ($m | length) == 1 then $m[0] as $old | want($f; $old) as $new
            | select($new != $old)
            | {op: "update", name: $f.name, id: $old._id, body: $new,
               changed: ([$new | to_entries[] | select(.value != $old[.key]) | .key] | join(", "))}
          else {op: "create", name: $f.name, body: want($f; null), changed: "new"} end ]
      + [ $L[] | select(.name as $nm | $F | map(.name) | index($nm) | not) | {op: "extra", name: .name, id: ._id, changed: "on the controller, not in the file"} ]'
}

case $cmd in
  apply)  [[ -f $FILE ]] || { echo "$FILE does not exist yet: run export first" >&2; exit 2; }
          plan > "$D/plan.json"
          jq -r '.[] | "\(if .op == "extra" then "extra " else .op end)  \(.name)   [\(.changed)]"' "$D/plan.json"
          todo=$(jq '[.[] | select(.op != "extra")] | length' "$D/plan.json")
          if [[ $WRITE != --apply || -z ${JAR:-} ]]; then
            [[ -z ${JAR:-} ]] || unifi_logout
            echo "$todo would change. Nothing was changed: run again with --apply. (\"extra\" policies are never touched by apply: scripts/unifi-firewall.sh delete-policy \"<name>\" removes one, export puts them in the file.)"; exit 0
          fi
          i=0
          while [[ $i -lt $(jq length "$D/plan.json") ]]; do
            op=$(jq -r ".[$i].op" "$D/plan.json"); name=$(jq -r ".[$i].name" "$D/plan.json"); i=$((i + 1))
            [[ $op == extra ]] && continue
            if [[ $op == update ]]; then
              code=$(uc -sS -o "$D/out.json" -w '%{http_code}' -b "$JAR" -X PUT -H 'Content-Type: application/json' \
                -d "$(jq -c ".[$((i - 1))].body" "$D/plan.json")" "$BASE/v2/api/site/$SITE/firewall-policies/$(jq -r ".[$((i - 1))].id" "$D/plan.json")")
            else
              code=$(uc -sS -o "$D/out.json" -w '%{http_code}' -b "$JAR" -X POST -H 'Content-Type: application/json' \
                -d "$(jq -c ".[$((i - 1))].body" "$D/plan.json")" "$BASE/v2/api/site/$SITE/firewall-policies")
            fi
            [[ $code == 200 || $code == 201 ]] || { echo "$op of \"$name\" failed (HTTP $code): $(head -c 400 "$D/out.json")" >&2; unifi_logout; exit 5; }
            echo "done: $op  $name"
          done
          unifi_logout
          echo "$todo changed. Run: scripts/unifi-firewall.sh export" ;;
  delete-policy)
          # Only a custom policy, only one, only by its exact name. Shown as export would write it.
          n=$(jq --arg n "$NAME" '[.[] | select(.name == $n)] | length' "$D/policies.json")
          if [[ $n != 1 ]]; then
            [[ -z ${JAR:-} ]] || unifi_logout
            if [[ $n == 0 ]]; then echo "no policy named \"$NAME\" on the controller. Custom policies there that the file does not have: $(jq -c '.[] | select(.predefined | not) | .name' "$D/policies.json" | while IFS= read -r q; do grep -qxF -- "  - name: $q" "$FILE" || printf '%s  ' "$q"; done)" >&2
            else echo "the controller has $n policies named \"$NAME\": rename one first (rename-policies)" >&2; fi
            exit 4
          fi
          if jq -e --arg n "$NAME" '.[] | select(.name == $n) | .predefined' "$D/policies.json" >/dev/null; then
            [[ -z ${JAR:-} ]] || unifi_logout
            echo "\"$NAME\" is a built-in policy: those are not deleted" >&2; exit 4
          fi
          id=$(jq -r --arg n "$NAME" '.[] | select(.name == $n) | ._id' "$D/policies.json")
          render | awk -v want="  - name: $(jq -cn --arg n "$NAME" '$n')" '$0 == want { p = 1; print; next } p && /^  - name: / { p = 0 } p'
          if [[ $WRITE != --apply || -z ${JAR:-} ]]; then
            [[ -z ${JAR:-} ]] || unifi_logout
            echo "1 policy would be deleted. Nothing was changed: run again with --apply."; exit 0
          fi
          # DELETE on the policy; a controller that does not take that (404/405) gets the list form
          # the UI uses. Either way the proof is the next read: the policy is gone or this fails.
          code=$(uc -sS -o "$D/out.json" -w '%{http_code}' -b "$JAR" -X DELETE "$BASE/v2/api/site/$SITE/firewall-policies/$id")
          if [[ $code == 404 || $code == 405 ]]; then
            code=$(uc -sS -o "$D/out.json" -w '%{http_code}' -b "$JAR" -X POST -H 'Content-Type: application/json' \
              -d "$(jq -cn --arg i "$id" '[$i]')" "$BASE/v2/api/site/$SITE/firewall-policies/batch-delete")
          fi
          [[ $code == 200 || $code == 204 ]] || { echo "delete of \"$NAME\" failed (HTTP $code): $(head -c 400 "$D/out.json")" >&2; unifi_logout; exit 5; }
          get policies "/v2/api/site/$SITE/firewall-policies"
          unifi_logout
          if jq -e --arg i "$id" 'any(.[]; ._id == $i)' "$D/policies.json" >/dev/null; then
            echo "the controller answered HTTP $code but \"$NAME\" is still there" >&2; exit 5
          fi
          echo "deleted: $NAME. Check: scripts/unifi-firewall.sh diff" ;;
  export) mkdir -p "$(dirname "$FILE")"; render > "$FILE"
          echo "wrote $FILE: $(grep -c '^  - name:' "$FILE") policies, $(sed -n '/^groups:/,/^policies:/p' "$FILE" | grep -c '^  "') groups" ;;
  diff)   [[ -f $FILE ]] || { echo "$FILE does not exist yet: run export first" >&2; exit 2; }
          if render | diff -u --label "git: $FILE" --label "live controller" "$FILE" -; then echo "in sync: the controller matches $FILE"
          else echo; echo "DRIFT: the controller differs from $FILE (lines with + are live, lines with - are in git)"; exit 1; fi ;;
esac
