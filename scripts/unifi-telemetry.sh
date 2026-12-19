#!/usr/bin/env bash
# UniFi's own reporting home (analytics, crash reports to Sentry, usage data) off, from
# network/unifi/telemetry.tsv (docs/5-security/Telemetry.md: nothing reports home).
#
#   scripts/unifi-telemetry.sh find            list every setting whose name looks like reporting
#                                              (analytics, crash, sentry, telemetry, usage, ...),
#                                              in the Network application and in UniFi OS, with its
#                                              value: how to find the keys for the file (reads only)
#   scripts/unifi-telemetry.sh                 show what differs from the file (reads only)
#   scripts/unifi-telemetry.sh --apply         set it
#
# The file's lines: where, section or path, field, value (JSON: false, true, a number, "text").
#   network <section> <field> <value>   a Network setting (rest/setting/<section>)
#   os      <path>    <field> <value>   a UniFi OS setting at /api/<path> (PUT with the field)
# Only the fields in the file are touched; the rest of each setting goes back as it was.
# Login: scripts/unifi-login.sh. Looking uses the read-only account where it can be decrypted,
# otherwise it asks; --apply always asks for the homelab-api password (hidden, not stored).
# Exit code without --apply: 0 nothing to change, 1 the controller differs from the file.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
MODE=${1:-}; MAP=network/unifi/telemetry.tsv
case $MODE in ""|--apply|find) ;; *) sed -n '2,21p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; S=default; D=$(mktemp -d); JAR=$D/jar; trap 'rm -rf "$D"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh; unifi_login "$([[ $MODE == --apply ]] && echo --apply)"
LOOKS='analytic|crash|sentry|telemetr|usage|report|improve|share|diagnos|tracking|metrics|support'
# The UniFi OS pages that hold console-wide settings (not all exist on every version: a missing one is skipped).
OS_PATHS=(system system/settings system/advanced settings users/self/settings)

if [[ $MODE == find ]]; then
  uc -fsS -b "$JAR" "$BASE/api/s/$S/rest/setting" > "$D/set.json" || { echo "cannot read the Network settings"; unifi_logout; exit 3; }
  echo "== Network application (network <section> <field> <value>)"
  jq -r --arg re "$LOOKS" '.data[] | .key as $k | to_entries[] | select(.key | test($re; "i"))
    | select(.value | type == "boolean" or type == "number" or (type == "string" and length < 60))
    | "network\t\($k)\t\(.key)\t\(.value | tojson)"' "$D/set.json"
  echo "== UniFi OS (os <path> <field> <value>)"
  for p in "${OS_PATHS[@]}"; do
    code=$(uc -sS -b "$JAR" -o "$D/os.json" -w '%{http_code}' "$UNIFI_HOST/api/$p") || code=000
    [[ $code == 200 ]] || { echo "(api/$p: HTTP $code, skipped)"; continue; }
    jq -r --arg re "$LOOKS" --arg p "$p" 'paths(scalars) as $path | ($path | map(tostring) | join(".")) as $f
      | select($f | test($re; "i")) | getpath($path) as $v
      | select($v | type == "boolean" or type == "number" or (type == "string" and length < 60))
      | "os\t\($p)\t\($f)\t\($v | tojson)"' "$D/os.json" 2>/dev/null
  done
  unifi_logout; exit 0
fi

[[ -r $MAP ]] || { echo "cannot read $MAP"; unifi_logout; exit 2; }
uc -fsS -b "$JAR" "$BASE/api/s/$S/rest/setting" > "$D/set.json" || { echo "cannot read the Network settings"; unifi_logout; exit 3; }
n=0
while IFS=$'\t' read -r where sect field want _ || [[ -n ${where:-} ]]; do
  [[ -z $where || $where == \#* ]] && continue
  jq -e . >/dev/null 2>&1 <<<"$want" || { echo "skip  $where $sect $field: value is not JSON ($want)"; continue; }
  if [[ $where == network ]]; then
    rec=$(jq -c --arg k "$sect" '.data[] | select(.key == $k)' "$D/set.json")
    [[ -n $rec ]] || { echo "skip  network $sect: no such setting"; continue; }
    have=$(jq -c --arg f "$field" '.[$f]' <<<"$rec")
    [[ $(jq -c . <<<"$want") == "$have" ]] && { echo "ok    network $sect.$field = $have"; continue; }
    echo "set   network $sect.$field: $have -> $want"; n=$((n + 1))
    [[ $MODE == --apply ]] || continue
    uc -sS -b "$JAR" -o "$D/out.json" -X PUT -H 'Content-Type: application/json' \
      -d "$(jq -c --arg f "$field" --argjson v "$want" '.[$f] = $v' <<<"$rec")" "$BASE/api/s/$S/rest/setting/$sect/$(jq -r ._id <<<"$rec")"
    jq -e '.meta.rc == "ok"' "$D/out.json" >/dev/null 2>&1 && echo "   done" || { echo "   FAILED: $(head -c 300 "$D/out.json")"; unifi_logout; exit 5; }
  elif [[ $where == os ]]; then
    code=$(uc -sS -b "$JAR" -o "$D/os.json" -w '%{http_code}' "$UNIFI_HOST/api/$sect") || code=000
    [[ $code == 200 ]] || { echo "skip  os $sect: HTTP $code"; continue; }
    path=$(jq -c --arg f "$field" '$f | split(".") | map(tonumber? // .)' <<<null)
    have=$(jq -c --argjson p "$path" 'getpath($p)' "$D/os.json")
    [[ $(jq -c . <<<"$want") == "$have" ]] && { echo "ok    os $sect $field = $have"; continue; }
    echo "set   os $sect $field: $have -> $want"; n=$((n + 1))
    [[ $MODE == --apply ]] || continue
    code=$(uc -sS -b "$JAR" -o "$D/out.json" -w '%{http_code}' -X PUT -H 'Content-Type: application/json' \
      -d "$(jq -c --argjson p "$path" --argjson v "$want" 'null | setpath($p; $v)' <<<null)" "$UNIFI_HOST/api/$sect") || code=000
    [[ $code == 200 ]] && echo "   done" || { echo "   FAILED: HTTP $code $(head -c 300 "$D/out.json")"; unifi_logout; exit 5; }
  else
    echo "skip  line with '$where': the first column is network or os"
  fi
done < "$MAP"
unifi_logout
unifi_finish "$n" "$MODE"
