#!/usr/bin/env bash
# Port forwards and UPnP on the UniFi gateway vs network/unifi/port-forwards.tsv. Reads only.
#   scripts/unifi-portforwards.sh     exit 0: the controller has exactly the forwards in the file
#                                     and UPnP is off; exit 1: it differs (printed)
# Forwards are created and removed in the UI (rare, and each one is a hole in the firewall); this
# script makes sure nothing is open that git does not know about. Checked hourly by
# scripts/config-drift.sh. Login: scripts/unifi-login.sh (the read-only account where it can be
# decrypted, otherwise it asks).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=network/unifi/port-forwards.tsv
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
BASE=https://unifi.hughboi.cc; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh; unifi_login ""
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/portforward" > "$D/pf.json" || { echo "could not read the port forwards"; exit 3; }
curl -fsS -b "$JAR" "$BASE/api/s/$S/rest/setting" > "$D/set.json" || { echo "could not read the settings"; exit 3; }
curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout" || true
jq -r '.data[] | [.name, (.proto // "tcp_udp"), (.dst_port // ""), (.fwd // ""), (.fwd_port // ""), (if .enabled == false then "disabled" else "" end)] | @tsv' "$D/pf.json" \
  | sed 's/\t$//' | sort > "$D/live.tsv"
grep -vE '^\s*(#|$)' "$FILE" | sort > "$D/file.tsv"
bad=0
if ! diff -u --label "live port forwards" --label "git: $FILE" "$D/live.tsv" "$D/file.tsv" > "$D/diff"; then
  echo "port forwards differ (lines with - are on the gateway, + are in git):"; tail -n +3 "$D/diff"; bad=1
else
  echo "port forwards: $(wc -l < "$D/file.tsv" | tr -d ' ') on the gateway, as in git"
fi
upnp=$(jq -r '[.data[] | select(.key == "usg") | .upnp_enabled][0] // false' "$D/set.json")
if [[ $upnp == true ]]; then echo "UPnP is ON: devices can open forwards by themselves (turn it off: Settings, Internet)"; bad=1
else echo "UPnP: off"; fi
exit "$bad"
