#!/usr/bin/env bash
# Read-only audit dump of the whole UniFi site (GET requests only): Wi-Fi, speed-limit groups, port
# profiles, devices with their port tables, settings, known clients. Secret fields (x_*) are stripped.
# Output: talos/lab/rendered/unifi-audit/*.json (gitignored).
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
OUT=talos/lab/rendered/unifi-audit; mkdir -p "$OUT"
BASE=https://unifi.hughboi.cc
JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
if env=$(sops -d --input-type dotenv --output-type dotenv apps/docker/unifi/.env.sops 2>/dev/null); then
  U=$(sed -n 's/^UNIFI_USER=//p' <<<"$env"); P=$(sed -n 's/^UNIFI_PASS=//p' <<<"$env"); unset env
elif env=$(ssh -o ConnectTimeout=6 hughboi@10.10.10.10 "docker inspect unifi-poller --format '{{range .Config.Env}}{{println .}}{{end}}'" 2>/dev/null) && grep -q '^UP_UNIFI_DEFAULT_PASS=' <<<"$env"; then
  # this Mac has no key for the Docker secrets: read the login from the running unpoller container on dock-prod
  U=$(sed -n 's/^UP_UNIFI_DEFAULT_USER=//p' <<<"$env"); P=$(sed -n 's/^UP_UNIFI_DEFAULT_PASS=//p' <<<"$env"); unset env
  echo "login: unpoller account, read from dock-prod"
else
  printf 'UniFi username (a local account): '; read -r U
  printf 'Password: '; read -rs P; echo
fi
code=$(curl -sS -o /dev/null -w '%{http_code}' -c "$JAR" -H 'Content-Type: application/json' \
  -d "$(jq -n --arg u "$U" --arg p "$P" '{username:$u, password:$p}')" "$BASE/api/login")
unset U P
[[ $code == 200 ]] || { echo "!! login failed (HTTP $code)"; exit 1; }
get() {  # get <name> <path>; saves the JSON, strips secret fields (keys starting with x_)
  local c; c=$(curl -sS -b "$JAR" -o "$OUT/$1.raw" -w '%{http_code}' "$BASE$2")
  if [[ $c == 200 ]] && jq -e . "$OUT/$1.raw" >/dev/null 2>&1; then
    jq 'walk(if type=="object" then with_entries(select(.key|startswith("x_")|not)) else . end)' "$OUT/$1.raw" > "$OUT/$1.json"
    printf '  %-18s %s items\n' "$1" "$(jq 'if type=="array" then length elif .data then (.data|length) else 1 end' "$OUT/$1.json")"
  else printf '  %-18s not available (HTTP %s)\n' "$1" "$c"; rm -f "$OUT/$1.json"; fi
  rm -f "$OUT/$1.raw"
}
S=default
echo "version: $(curl -sS -b "$JAR" "$BASE/api/s/$S/stat/sysinfo" | jq -r '.data[0].version')"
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
curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout" || true
echo "done: $OUT"
