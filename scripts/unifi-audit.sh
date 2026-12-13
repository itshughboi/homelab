#!/usr/bin/env bash
# Read-only audit dump of the whole UniFi site (GET requests only): Wi-Fi, speed-limit groups, port
# profiles, devices with their port tables, settings, known clients. Secret fields (x_*) are stripped.
# Output: talos/lab/rendered/unifi-audit/*.json (gitignored).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
OUT=talos/lab/rendered/unifi-audit; mkdir -p "$OUT"
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}
JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
if [[ -n ${UNIFI_USER:-} ]]; then   # a named account: ask for its password, skip the stored logins
  U=$UNIFI_USER; P=${UNIFI_PASS:-}; [[ -n $P ]] || { printf 'Password for %s: ' "$U" >&2; read -rs P; echo >&2; }
elif env=$(sops -d --output-type json network/unifi/poller-secrets.sops.yaml 2>/dev/null); then   # the view-only account (Athena can decrypt it)
  U=$(jq -r .unifi_poller_user <<<"$env"); P=$(jq -r .unifi_poller_password <<<"$env"); unset env
else
  printf 'UniFi username (a local account): '; read -r U
  printf 'Password: '; read -rs P; echo
fi
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
unifi_session "$U" "$P" || { echo "!! login failed"; exit 1; }
unset U P
get() {  # get <name> <path>; saves the JSON, strips secret fields (keys starting with x_)
  local c; c=$(uc -sS -b "$JAR" -o "$OUT/$1.raw" -w '%{http_code}' "$BASE$2")
  if [[ $c == 200 ]] && jq -e . "$OUT/$1.raw" >/dev/null 2>&1; then
    jq 'walk(if type=="object" then with_entries(select(.key|startswith("x_")|not)) else . end)' "$OUT/$1.raw" > "$OUT/$1.json"
    printf '  %-18s %s items\n' "$1" "$(jq 'if type=="array" then length elif .data then (.data|length) else 1 end' "$OUT/$1.json")"
  else printf '  %-18s not available (HTTP %s)\n' "$1" "$c"; rm -f "$OUT/$1.json"; fi
  rm -f "$OUT/$1.raw"
}
S=default
echo "version: $(uc -sS -b "$JAR" "$BASE/api/s/$S/stat/sysinfo" | jq -r '.data[0].version')"
echo "exported:"
get networks       "/api/s/$S/rest/networkconf"
get wlans          "/api/s/$S/rest/wlanconf"
get wlan-groups    "/api/s/$S/rest/wlangroup"
get ap-groups      "/v2/api/site/$S/apgroups"
get user-groups    "/api/s/$S/rest/usergroup"
get port-profiles  "/api/s/$S/rest/portconf"
get devices        "/api/s/$S/stat/device"
get settings       "/api/s/$S/rest/setting"
get known-clients  "/api/s/$S/rest/user"
get active-clients "/api/s/$S/stat/sta"
get port-forwards  "/api/s/$S/rest/portforward"
get static-routes  "/api/s/$S/rest/routing"
get dyndns         "/api/s/$S/rest/dynamicdns"
get radius         "/api/s/$S/rest/radiusprofile"
get schedules      "/api/s/$S/rest/scheduletask"
get tags           "/api/s/$S/rest/tag"
get zones          "/v2/api/site/$S/firewall/zone"
get traffic-rules  "/v2/api/site/$S/trafficrules"
get traffic-routes "/v2/api/site/$S/trafficroutes"
get admins         "/api/stat/admin"
unifi_logout
echo "done: $OUT"
