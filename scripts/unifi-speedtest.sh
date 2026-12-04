#!/usr/bin/env bash
# Changes ONE controller setting: the schedule of the gateway's automatic WAN speed test.
#   scripts/unifi-speedtest.sh                  (default: once a day at midnight, which is what the
#                                                 gateway runs and what was decided on 2026-11-28, #253)
#   scripts/unifi-speedtest.sh "0 */4 * * *"    (any other schedule: every 4 hours, for example)
# Needs the local admin: asks for the homelab-api password (hidden, not stored).
set -uo pipefail
CRON=${1:-"0 0 * * *"}
BASE=https://unifi.hughboi.cc; JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
U=${UNIFI_USER:-homelab-api}; printf 'Password for %s: ' "$U" >&2; read -rs P; echo >&2
code=$(curl -sS -o /dev/null -w '%{http_code}' -c "$JAR" -H 'Content-Type: application/json' -d "$(jq -n --arg u "$U" --arg p "$P" '{username:$u, password:$p}')" "$BASE/api/login"); unset U P
[[ $code == 200 ]] || { echo "login failed (HTTP $code)"; exit 1; }
cur=$(curl -sS -b "$JAR" "$BASE/api/s/default/rest/setting" | jq -c '.data[] | select(.key=="auto_speedtest")')
id=$(jq -r '._id' <<<"$cur")
[[ -n $id && $id != null ]] || { echo "auto_speedtest setting not found; nothing changed"; exit 1; }
echo "before: $(jq -c '{enabled, cron_expr}' <<<"$cur")"
out=$(curl -sS -b "$JAR" -X PUT -H 'Content-Type: application/json' \
  -d "$(jq -c --arg c "$CRON" '. + {cron_expr:$c, enabled:true}' <<<"$cur")" "$BASE/api/s/default/rest/setting/auto_speedtest/$id")
echo "controller answered: $(jq -c '.meta' <<<"$out")"
echo "after:  $(curl -sS -b "$JAR" "$BASE/api/s/default/rest/setting" | jq -c '.data[] | select(.key=="auto_speedtest") | {enabled, cron_expr}')"
# The controller keeps its own scheduled task "speedtest" in step with this setting (it picks the
# minute itself, e.g. "39 */4 * * *"); it can't be set directly (api.err.InvalidPayload).
echo "task:   $(curl -sS -b "$JAR" "$BASE/api/s/default/rest/scheduletask" | jq -c '.data[] | select(.action=="speedtest") | {name, cron_expr}')"
curl -sS -o /dev/null -b "$JAR" -X POST "$BASE/api/logout"
