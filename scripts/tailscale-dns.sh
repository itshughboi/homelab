#!/usr/bin/env bash
# The tailnet's DNS settings as a file in git: network/tailscale/dns.json (the DNS page of the
# Tailscale admin console: global nameservers, MagicDNS on/off, search domains, split DNS).
#
#   scripts/tailscale-dns.sh            show how the file differs from the live settings (reads only)
#   scripts/tailscale-dns.sh --apply    the same, then make the file the live settings
#   scripts/tailscale-dns.sh export     overwrite the file with the live settings (first run, or
#                                       after a change made in the admin console on purpose)
#
# The file:
#   { "nameservers": ["10.10.10.10"],                  global nameservers, in order
#     "magicDNS": true,
#     "searchPaths": ["hughboi.cc"],                   search domains
#     "splitDns": { "talos.hughboi.cc": ["10.10.10.10"] } }   domain -> its nameservers
# Not handled here: the "Override DNS servers" switch and the tailnet's name. Those stay a click
# in the console.
#
# Login: the OAuth client "homelab-policy" (scopes: Policy File write, DNS write). Its ID is below
# (not a secret); the secret is asked for, hidden, and not stored (it is in Vaultwarden), or taken
# from TAILSCALE_CLIENT_SECRET. Reading only needs the DNS read scope: scripts/config-drift.sh
# runs this with the read-only client. --apply refuses on a branch that does not contain the
# latest main (an old file would put old settings back); --apply --old-branch-ok skips that.
# Needs curl, jq and git.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=network/tailscale/dns.json
API=https://api.tailscale.com/api/v2/tailnet/-/dns
CID=${TAILSCALE_CLIENT_ID:-kdVu9dvg9721CNTRL}
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export ]] || { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
if [[ $cmd == --apply && ${2:-} != --old-branch-ok ]]; then
  git fetch -q origin main 2>/dev/null || { echo "NOT APPLIED: could not fetch origin/main to check that this branch is current. Fix the connection to Gitea, or add --old-branch-ok to skip the check."; exit 6; }
  if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "NOT APPLIED: branch $(git rev-parse --abbrev-ref HEAD) does not contain the latest main, so its $FILE may be an old one."
    echo "Switch to main (git switch main && git pull) or merge main into this branch, then run again. To apply anyway: --apply --old-branch-ok"
    exit 6
  fi
fi
# One shape for both sides: every key present, object keys sorted. The order of nameservers is
# kept (it is the order they are tried in).
NORM='{nameservers: (.nameservers // []), magicDNS: (.magicDNS // false), searchPaths: (.searchPaths // []), splitDns: (.splitDns // {})}'
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
if [[ $cmd != export ]]; then
  [[ -r $FILE ]] || { echo "cannot read $FILE (first time: scripts/tailscale-dns.sh export)"; exit 2; }
  jq -S "$NORM" "$FILE" > "$D/file.json" 2>"$D/err" || { echo "$FILE is not valid JSON: $(cat "$D/err")"; exit 4; }
  jq -e '(.nameservers | type == "array") and (.magicDNS | type == "boolean") and (.searchPaths | type == "array") and (.splitDns | type == "object") and ([.splitDns[] | type == "array"] | all)' "$D/file.json" >/dev/null \
    || { echo "$FILE has the wrong shape: nameservers and searchPaths are lists, magicDNS is true or false, splitDns maps a domain to a list of nameservers"; exit 4; }
fi
SEC=${TAILSCALE_CLIENT_SECRET:-}
[[ -n $SEC ]] || { printf 'Secret of OAuth client %s: ' "$CID" >&2; read -rs SEC; echo >&2; }
# With the secret of another client Tailscale logs in as that client and the calls fail with a
# misleading error (2026-11-28).
if [[ $SEC == tskey-client-* && $SEC != tskey-client-"$CID"-* ]]; then
  unset SEC; echo "that is the secret of a different OAuth client. This script needs the one of client $CID."; exit 1
fi
TOKEN=$(curl -sS -d "client_id=$CID" -d "client_secret=$SEC" "https://api.tailscale.com/api/v2/oauth/token" | jq -r '.access_token // empty'); unset SEC
[[ -n $TOKEN ]] || { echo "login failed: wrong secret, or the OAuth client was revoked"; exit 1; }

get() { # path file
  local code
  code=$(curl -sS -o "$2" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" "$API/$1")
  [[ $code == 200 ]] && return 0
  echo "could not read the live DNS settings ($1, HTTP $code): $(head -c 300 "$2")"
  [[ $code == 403 || $code == 404 ]] && echo "The OAuth client $CID probably lacks the DNS scope (Read to look, Write to apply): admin console -> Settings -> Trust credentials."
  exit 3
}
read_live() { # file
  get nameservers "$D/ns.json"; get preferences "$D/pref.json"; get searchpaths "$D/sp.json"; get split-dns "$D/split.json"
  jq -S -n --slurpfile ns "$D/ns.json" --slurpfile pref "$D/pref.json" --slurpfile sp "$D/sp.json" --slurpfile split "$D/split.json" \
    '{nameservers: ($ns[0].dns // []), magicDNS: ($pref[0].magicDNS // false), searchPaths: ($sp[0].searchPaths // []), splitDns: ($split[0] // {})}' > "$1"
}
read_live "$D/live.json"

if [[ $cmd == export ]]; then
  mkdir -p "$(dirname "$FILE")"; cp "$D/live.json" "$FILE"
  echo "wrote $FILE from the live settings:"; cat "$FILE"; exit 0
fi
if diff -u --label "live DNS settings" --label "git: $FILE" "$D/live.json" "$D/file.json" > "$D/diff"; then
  echo "in sync: the live DNS settings match the file"; exit 0
fi
cat "$D/diff"; echo
if [[ $cmd != --apply ]]; then
  echo "The live DNS settings differ (lines with + are in git, lines with - are live). Nothing was changed: run again with --apply."; exit 0
fi

send() { # method path jq-filter-for-the-body
  local code
  code=$(jq -c "$3" "$D/file.json" | curl -sS -o "$D/out.json" -w '%{http_code}' -X "$1" -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/json' --data-binary @- "$API/$2")
  [[ $code == 200 ]] && return 0
  echo "NOT APPLIED ($2, HTTP $code): $(head -c 400 "$D/out.json")"
  [[ $code == 403 ]] && echo "The OAuth client $CID needs the DNS scope with Write."
  echo "Parts sent before this one are live already: run the script again without --apply to see where things stand."
  exit 5
}
# Only the parts that differ are sent. MagicDNS last: Tailscale refuses to turn it on while there
# is no nameserver.
part() { ! diff -q <(jq -S "$1" "$D/live.json") <(jq -S "$1" "$D/file.json") >/dev/null; }
part .nameservers && { send POST nameservers '{dns: .nameservers}'; echo "applied: global nameservers"; }
part .searchPaths && { send POST searchpaths '{searchPaths: .searchPaths}'; echo "applied: search domains"; }
part .splitDns    && { send PUT  split-dns   '.splitDns'; echo "applied: split DNS"; }
part .magicDNS    && { send POST preferences '{magicDNS: .magicDNS}'; echo "applied: MagicDNS"; }
read_live "$D/after.json"
if diff -u --label "live DNS settings" --label "git: $FILE" "$D/after.json" "$D/file.json"; then
  echo "done: the live DNS settings are now $FILE"
else
  echo "!!! NOT DONE: Tailscale accepted the calls but the live settings still differ (above)."; exit 5
fi
