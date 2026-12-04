#!/usr/bin/env bash
# The Tailscale access policy as a file in git: network/tailscale/policy.hujson.
#
#   scripts/tailscale-policy.sh            check the file with Tailscale (syntax, rules, tests) and
#                                          show how it differs from the live policy (reads only)
#   scripts/tailscale-policy.sh --apply    the same, then make the file the live policy
#                                          (Tailscale re-formats what it saves; the file is
#                                          rewritten to match, commit that)
#   scripts/tailscale-policy.sh export     overwrite the file with the live policy
#
# Login: the OAuth client "homelab-policy" (scope: Policy File, write). Its ID is below (not a
# secret); the secret is asked for, hidden, and not stored (it is in Vaultwarden), or taken from
# TAILSCALE_CLIENT_SECRET. --apply refuses if the live policy changed since it was read (someone
# edited it in the admin console): run export or merge that change into the file first.
# --apply also refuses on a branch that does not contain the latest main: such a branch can hold
# an old policy file, and applying it puts the old policy back (2026-11-27). Merge main into the
# branch, or add --old-branch-ok as a second argument if that really is what you want.
# Needs curl, jq and git.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
FILE=network/tailscale/policy.hujson
API=https://api.tailscale.com/api/v2
CID=${TAILSCALE_CLIENT_ID:-kdVu9dvg9721CNTRL}
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export ]] || { sed -n '2,18p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
if [[ $cmd == --apply && ${2:-} != --old-branch-ok ]]; then
  git fetch -q origin main 2>/dev/null || { echo "NOT APPLIED: could not fetch origin/main to check that this branch is current. Fix the connection to Gitea, or add --old-branch-ok to skip the check."; exit 6; }
  if ! git merge-base --is-ancestor origin/main HEAD; then
    echo "NOT APPLIED: branch $(git rev-parse --abbrev-ref HEAD) does not contain the latest main, so its $FILE may be an old one."
    echo "Switch to main (git switch main && git pull) or merge main into this branch, then run again. To apply anyway: --apply --old-branch-ok"
    exit 6
  fi
fi
[[ $cmd == export || -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
SEC=${TAILSCALE_CLIENT_SECRET:-}
[[ -n $SEC ]] || { printf 'Secret of OAuth client %s: ' "$CID" >&2; read -rs SEC; echo >&2; }
# A client secret carries its client's ID (tskey-client-<ID>-...). With the secret of another
# client Tailscale still logs in, as that other client, and every call then fails with a
# misleading 404 (2026-11-28).
if [[ $SEC == tskey-client-* && $SEC != tskey-client-"$CID"-* ]]; then
  unset SEC; echo "that is the secret of a different OAuth client. This script needs the one of homelab-policy ($CID)."; exit 1
fi
TOKEN=$(curl -sS -d "client_id=$CID" -d "client_secret=$SEC" "$API/oauth/token" | jq -r '.access_token // empty'); unset SEC
[[ -n $TOKEN ]] || { echo "login failed: wrong secret, or the OAuth client was revoked"; exit 1; }
code=$(curl -sS -o "$D/live.hujson" -D "$D/head" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Accept: application/hujson' "$API/tailnet/-/acl")
[[ $code == 200 ]] || { echo "could not read the live policy (HTTP $code): $(head -c 300 "$D/live.hujson")"; exit 3; }
etag=$(tr -d '\r' < "$D/head" | sed -n 's/^[Ee][Tt][Aa][Gg]: *//p' | tail -1)

if [[ $cmd == export ]]; then
  mkdir -p "$(dirname "$FILE")"; cp "$D/live.hujson" "$FILE"
  echo "wrote $FILE ($(wc -l < "$FILE" | tr -d ' ') lines) from the live policy"; exit 0
fi

code=$(curl -sS -o "$D/val.json" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/hujson' --data-binary "@$FILE" "$API/tailnet/-/acl/validate")
if [[ $code != 200 ]] || jq -e '.message? // empty | length > 0' "$D/val.json" >/dev/null 2>&1; then
  echo "NOT VALID (HTTP $code): Tailscale rejects $FILE"; jq . "$D/val.json" 2>/dev/null || head -c 600 "$D/val.json"; echo; exit 4
fi
echo "valid: Tailscale accepts $FILE"
if diff -u --label "live policy" --label "git: $FILE" "$D/live.hujson" "$FILE" > "$D/diff"; then
  echo "in sync: the live policy matches the file"; exit 0
fi
cat "$D/diff"; echo
if [[ $cmd != --apply ]]; then
  echo "The live policy differs (lines with + are in git, lines with - are live). Nothing was changed: run again with --apply."; exit 0
fi
[[ -n $etag ]] || { echo "no ETag from Tailscale: refusing to write without it"; exit 3; }
code=$(curl -sS -o "$D/out.json" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Content-Type: application/hujson' -H "If-Match: $etag" --data-binary "@$FILE" "$API/tailnet/-/acl")
if [[ $code == 412 ]]; then echo "NOT APPLIED: the live policy changed while this ran. Run the script again."; exit 5; fi
[[ $code == 200 ]] || { echo "NOT APPLIED (HTTP $code): $(head -c 600 "$D/out.json")"; exit 5; }
echo "applied: the live policy is now $FILE"
# Tailscale re-formats the file when it saves it (alignment, one list item per line). Take that
# formatting back into the file, so the next run reports "in sync" instead of a formatting diff.
code=$(curl -sS -o "$D/saved.hujson" -w '%{http_code}' -H "Authorization: Bearer $TOKEN" -H 'Accept: application/hujson' "$API/tailnet/-/acl")
if [[ $code == 200 ]] && ! cmp -s "$D/saved.hujson" "$FILE"; then
  cp "$D/saved.hujson" "$FILE"
  echo "$FILE was rewritten in Tailscale's formatting (same rules): commit it."
fi
