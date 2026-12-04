#!/usr/bin/env bash
# The tags of the tailnet's devices as a file in git: network/tailscale/devices.tsv.
#
#   scripts/tailscale-devices.sh                list every device (owner, tags, key expiry,
#                                               routes) and say where it differs from the file
#                                               (reads only)
#   scripts/tailscale-devices.sh --apply NAME   give that one device the tags from the file and
#                                               turn its key expiry off; then read it back and
#                                               compare, including its approved routes
#
# Tagging keeps the device on the tailnet with the same address: no logout, nothing to do on the
# device. It stops being one of the owner's devices and becomes what policy.hujson allows its tag
# to be. One device per run, on purpose: check that you still reach it before the next one.
# Setting the tags themselves is something Tailscale only lets an admin do, in the console: the
# script says what the tags must be, waits, checks the result and does the rest.
# If the device had approved routes (the subnet router) and they are gone afterwards, the script
# approves them again.
# A device's line may name, in a third column, the routes it may have approved. A run that finds
# tags and key expiry right but the routes different sets exactly those routes (approving and
# un-approving). Tagging and changing routes never happen in the same run.
#
# Login: the OAuth client "homelab-devices" (scopes: Devices Core write, Devices Routes write;
# tags: tag:server, tag:gateway, tag:restricted, tag:proxmox). Its ID is below (not a secret); the secret
# is asked for, hidden, and not stored (it is in Vaultwarden), or taken from
# TAILSCALE_DEVICES_CLIENT_SECRET. A different client from the policy one, so each can only do
# its own job. --apply refuses on a branch that does not contain the latest main.
# Needs curl, jq and git.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=network/tailscale/devices.tsv
API=https://api.tailscale.com/api/v2
CID=${TAILSCALE_DEVICES_CLIENT_ID:-ks48LpWsDb11CNTRL}
cmd=${1:-}; want=${2:-}
[[ -z $cmd || ( $cmd == --apply && -n $want ) ]] || { sed -n '2,27p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
if [[ $cmd == --apply && ${3:-} != --old-branch-ok ]]; then
  git fetch -q origin main 2>/dev/null || { echo "NOT APPLIED: could not fetch origin/main to check that this branch is current (add --old-branch-ok after the name to skip the check)."; exit 6; }
  git merge-base --is-ancestor origin/main HEAD || { echo "NOT APPLIED: branch $(git rev-parse --abbrev-ref HEAD) does not contain the latest main, so its $FILE may be an old one."; exit 6; }
fi
# Third column of the file, optional: the routes that device may have approved. Empty = the
# script leaves its routes alone.
file_routes() { awk -F'\t' -v n="$1" '!/^#/ && $1==n {print $3}' "$FILE" | tr ',' '\n' | sed '/^$/d' | sort | paste -sd, -; }
file_tags() { awk -F'\t' -v n="$1" '!/^#/ && $1==n {print $2}' "$FILE" | tr ',' '\n' | sed '/^$/d' | sort | paste -sd, -; }
if [[ $cmd == --apply ]]; then
  wtags=$(file_tags "$want"); [[ -n $wtags ]] || { echo "$want is not in $FILE: nothing to apply"; exit 2; }
fi
[[ -n $CID ]] || { printf 'ID of OAuth client homelab-devices: ' >&2; read -r CID; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
SEC=${TAILSCALE_DEVICES_CLIENT_SECRET:-}
[[ -n $SEC ]] || { printf 'Secret of OAuth client %s: ' "$CID" >&2; read -rs SEC; echo >&2; }
# A client secret carries its client's ID (tskey-client-<ID>-...). With the secret of another
# client Tailscale still logs in, as that other client, and every call then fails with a
# misleading 404 (2026-11-28).
if [[ $SEC == tskey-client-* && $SEC != tskey-client-"$CID"-* ]]; then
  unset SEC; echo "that is the secret of a different OAuth client. This script needs the one of homelab-devices ($CID)."; exit 1
fi
TOKEN=$(curl -sS -d "client_id=$CID" -d "client_secret=$SEC" "$API/oauth/token" | jq -r '.access_token // empty'); unset SEC
[[ -n $TOKEN ]] || { echo "login failed: wrong ID or secret, or the OAuth client was revoked"; exit 1; }
call() { # METHOD PATH [JSON] -> body in $D/out, prints the HTTP code
  curl -sS -o "$D/out" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $TOKEN" ${3:+-H 'Content-Type: application/json' -d "$3"} "$API$2"
}
devices() { # one line per device: name, id, owner, tags, expiry off?, approved routes, address
  local code; code=$(call GET '/tailnet/-/devices?fields=all')
  [[ $code == 200 ]] || { echo "could not list the devices (HTTP $code): $(head -c 300 "$D/out")" >&2; return 1; }
  # "-" for every empty value: bash drops an empty tab-separated field and the columns shift
  # (a device that joined through an OAuth client has no owner at all).
  jq -r '.devices[] | [(.name | split(".")[0]), (.nodeId // .id), ((.user // "") | if . == "" then "-" else . end),
      ((.tags // []) | sort | join(",") | if . == "" then "-" else . end),
      (if .keyExpiryDisabled then "off" else "on" end),
      ((.enabledRoutes // []) | sort | join(",") | if . == "" then "-" else . end),
      ((.addresses // [])[0] // "-")] | @tsv' "$D/out" | sort
}

if [[ -z $cmd ]]; then
  devices > "$D/list" || exit 3
  drift=0
  printf '%-20s %-26s %-16s %-11s %-10s %s\n' NAME OWNER/TAGS ADDRESS KEY-EXPIRY ROUTES STATE
  : > "$D/routes"
  while IFS=$'\t' read -r name _ user tags exp routes addr; do
    wt=$(file_tags "$name")
    if [[ -z $wt ]]; then state="not in the file (owner's device)"
    elif [[ $tags != "$wt" || $exp != off ]]; then state="DIFFERS: file says $wt, key expiry off"; drift=1
    elif wr=$(file_routes "$name"); [[ -n $wr && $routes != "$wr" ]]; then state="ROUTES DIFFER: file says ${wr//,/ }"; drift=1
    else state="as in the file"; fi
    who=$tags; [[ $tags == - ]] && who=$user
    nr=-; [[ $routes != - ]] && { nr="$(tr ',' '\n' <<< "$routes" | wc -l | tr -d ' ') routes"; echo "approved routes of $name: ${routes//,/ }" >> "$D/routes"; }
    printf '%-20s %-26s %-16s %-11s %-10s %s\n' "$name" "$who" "$addr" "$exp" "$nr" "$state"
  done < "$D/list"
  cat "$D/routes"
  while IFS=$'\t' read -r n _; do
    [[ -z $n || $n == \#* ]] && continue
    cut -f1 "$D/list" | grep -qxF "$n" || { echo "in the file but not on the tailnet: $n"; drift=1; }
  done < "$FILE"
  [[ $drift == 0 ]] && echo "in sync: every listed device has its tags and no key expiry" || echo "Nothing was changed. Apply one device at a time: $0 --apply NAME"
  exit 0
fi

devices > "$D/list" || exit 3
line=$(awk -F'\t' -v n="$want" '$1==n' "$D/list")
[[ -n $line ]] || { echo "$want is not on the tailnet (names: $(cut -f1 "$D/list" | paste -sd' ' -))"; exit 2; }
IFS=$'\t' read -r _ id user tags exp routes _ <<< "$line"
echo "$want now: owner/tags ${tags/#-/$user}, key expiry $exp, approved routes $routes"
wroutes=$(file_routes "$want")
if [[ $tags == "$wtags" && $exp == off ]]; then
  if [[ -z $wroutes || $routes == "$wroutes" ]]; then echo "already as in the file: nothing to do"; exit 0; fi
  # Tags and key are right, only the approved routes differ from the file: set exactly those.
  echo "approved routes differ from the file. Setting them to: ${wroutes//,/ }"
  code=$(call POST "/device/$id/routes" "$(jq -nc --arg r "$wroutes" '{routes: ($r | split(","))}')")
  [[ $code == 200 ]] || { echo "NOT APPLIED (HTTP $code): $(head -c 300 "$D/out")"; exit 5; }
  sleep 2; devices > "$D/after" || exit 3
  IFS=$'\t' read -r _ _ _ _ _ routes2 _ <<< "$(awk -F'\t' -v i="$id" '$2==i' "$D/after")"
  echo "$want after: approved routes ${routes2//,/ }"
  [[ $routes2 == "$wroutes" ]] && echo "done. To put the old list back: POST the same call with $routes (or Machines -> $want -> Edit route settings)." || { echo "the approved routes are not what the file says"; exit 5; }
  exit 0
fi
if [[ $tags != "$wtags" ]]; then
  code=$(call POST "/device/$id/tags" "$(jq -nc --arg t "$wtags" '{tags: ($t | split(","))}')")
  if [[ $code == 200 ]]; then
    echo "tags set: $wtags"
  elif [[ $code == 400 ]] && grep -q 'not permitted' "$D/out"; then
    # Found 2026-11-28: the OAuth client may not set a device's tags, even tags it holds: not on
    # a device that belongs to a person, and not on one that is already tagged (the gateway,
    # tag:server -> tag:gateway). Only an admin can, in the console. The script waits for that
    # and then carries on (key expiry, routes, read-back).
    echo "Tailscale does not let this credential set the tags of a device: an admin has to."
    echo "In the admin console: Machines -> $want -> ... -> Edit ACL tags"
    echo "    its tags must end up as EXACTLY:  ${wtags//,/  }   (remove any other tag) -> Save"
    read -r -p "Press Enter here when that is saved. Type nothing else. (Ctrl+C stops; nothing was changed so far) " _
  else
    echo "NOT APPLIED: setting the tags failed (HTTP $code): $(head -c 400 "$D/out")"; echo "Nothing was changed on $want."; exit 5
  fi
fi
code=$(call POST "/device/$id/key" '{"keyExpiryDisabled": true}')
[[ $code == 200 ]] && echo "key expiry turned off" || echo "WARNING: could not turn key expiry off (HTTP $code): $(head -c 300 "$D/out"). Do it in the admin console: Machines -> $want -> Disable key expiry"
sleep 2
devices > "$D/after" || exit 3
IFS=$'\t' read -r _ _ _ tags2 exp2 routes2 _ <<< "$(awk -F'\t' -v i="$id" '$2==i' "$D/after")"
echo "$want after: tags $tags2, key expiry $exp2, approved routes $routes2"
if [[ $routes != - && $routes2 != "$routes" ]]; then
  echo "its approved routes changed ($routes -> $routes2): approving them again"
  code=$(call POST "/device/$id/routes" "$(jq -nc --arg r "$routes" '{routes: ($r | split(","))}')")
  [[ $code == 200 ]] && echo "routes approved again: $routes" || { echo "COULD NOT approve the routes (HTTP $code): $(head -c 300 "$D/out")"; echo "Approve them by hand NOW: admin console -> Machines -> $want -> Edit route settings"; exit 5; }
fi
if [[ $tags2 != "$wtags" ]]; then
  echo
  echo "!!! NOT DONE: $want has the tags  ${tags2//,/  }  but the file says  ${wtags//,/  }"
  echo "!!! Fix it in the admin console (Machines -> $want -> Edit ACL tags), then run this again."
  exit 5
fi
echo "done. Check from your own device that you still reach $want before the next one."
