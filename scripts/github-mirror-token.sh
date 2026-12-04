#!/usr/bin/env bash
# github-mirror-token.sh: put a new GitHub token into every Gitea push mirror that pushes to GitHub, in one go.
# For the yearly rotation (docs/5-security/rotation.tsv, github-mirror-token): on GitHub, Settings -> Developer
# settings -> Fine-grained tokens -> the mirror token -> Regenerate (1 year), then run this and paste the new value.
#
#   scripts/github-mirror-token.sh --list     the GitHub push mirrors, with last sync and error (changes nothing)
#   scripts/github-mirror-token.sh            ask for the new token (hidden) and swap it into each of them
#
# Gitea cannot edit a push mirror's password, so each entry is replaced. A working entry is replaced
# make-before-break (the new one must sync before the old one goes). An entry that already fails (the usual case:
# regenerating the token killed the old one) is removed first, because Gitea's "sync now" stops at a failing entry.
# Covers every repo the Gitea token can administer (yours and your organisations').
# GitHub user: GH_USER (default itshughboi). Gitea token: scripts/gitea-lib.sh. Needs curl and jq.
set -euo pipefail
cmd=${1:-swap}
case $cmd in --list|swap) ;; *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
GH_USER=${GH_USER:-itshughboi}
# shellcheck source=scripts/gitea-lib.sh
. "$(dirname "$0")/gitea-lib.sh"
trap 'unset TOK GH' EXIT
g() { # METHOD PATH [curl args]   (PATH below /api/v1; a body comes on stdin with --data-binary @-)
  local m=$1 p=$2; shift 2
  curl --fail-with-body -sS -X "$m" -H "Authorization: token $TOK" -H "Content-Type: application/json" "$@" "$API$p"
}

others_away() { # REPO ADDRESS KEEP-NAME: remove every entry to ADDRESS except KEEP-NAME (and leftovers of earlier runs)
  local old
  for old in $(g GET "/repos/$1/push_mirrors" | jq -r --arg a "$2" --arg n "$3" '.[] | select(.remote_address == $a and .remote_name != $n) | .remote_name'); do
    g DELETE "/repos/$1/push_mirrors/$old" >/dev/null
  done
}

repos=""; page=1
while :; do
  # /repos/search needs only repository access (the git token); /user/repos would also need the user scope
  batch=$(g GET "/repos/search?limit=50&page=$page" | jq '.data')
  [[ $(jq length <<<"$batch") -gt 0 ]] || break
  repos+=$(jq -r '.[] | select(.mirror | not) | select(.permissions.admin) | .full_name' <<<"$batch")$'\n'
  page=$((page + 1))
done

found=0; failed=""
if [[ $cmd == swap ]]; then
  read -rsp "New GitHub token (hidden): " GH </dev/tty; echo
  [[ $GH == github_pat_* || $GH == ghp_* ]] || { echo "that does not look like a GitHub token; nothing changed"; exit 1; }
fi
while IFS= read -r r; do
  [[ -n $r ]] || continue
  mirrors=$(g GET "/repos/$r/push_mirrors" 2>/dev/null || echo '[]')
  while IFS=$'\t' read -r name addr interval soc lu err; do
    [[ -n $name ]] || continue
    found=$((found + 1))
    if [[ $cmd == --list ]]; then
      printf '%-28s %s  last sync %s%s\n' "$r" "$addr" "${lu:-never}" "${err:+  ERROR: $err}"
      continue
    fi
    echo "$r -> $addr"
    # A rotated token is dead, so the old entry already fails. Gitea's "sync now" stops at a failing
    # entry, so a failing old entry is removed first; a working one is only removed once the new one synced.
    broken=false; [[ -n $err ]] && broken=true
    $broken && others_away "$r" "$addr" ""
    if ! resp=$(GH="$GH" jq -n --arg a "$addr" --arg u "$GH_USER" --arg i "$interval" --argjson s "$soc" \
      '{remote_address: $a, remote_username: $u, remote_password: env.GH, interval: $i, sync_on_commit: $s}' \
      | g POST "/repos/$r/push_mirrors" --data-binary @-); then
      echo "  Gitea refused the new mirror entry: ${resp:-no answer}"
      $broken && echo "  (the old entry was already failing and is removed: run this again once the cause is fixed)"
      failed+=" $r"; continue
    fi
    new=$(jq -r .remote_name <<<"$resp")
    g POST "/repos/$r/push_mirrors-sync" >/dev/null 2>&1 || true
    result=""
    for _ in $(seq 1 60); do
      sleep 3
      st=$(g GET "/repos/$r/push_mirrors" | jq -r --arg n "$new" '.[] | select(.remote_name == $n) | [(.last_update // ""), (.last_error // "")] | @tsv')
      IFS=$'\t' read -r nlu nerr <<<"$st"
      if [[ -n $nerr ]]; then result="error: $nerr"; break; fi
      # Gitea reports "never synced" as 0001-01-01 or 1970-01-01, depending on the version
      if [[ -n $nlu && $nlu != 0001-* && $nlu != 1970-* ]]; then result=ok; break; fi
    done
    if [[ $result == ok ]]; then
      others_away "$r" "$addr" "$new"
      echo "  new token works (synced), old mirror entry removed"
    elif $broken; then
      echo "  NOT CONFIRMED (${result:-no sync within 3 min}): the new entry stays, the old one was already failing."
      echo "  Check the token's repositories and permissions on GitHub, then Synchronize Now in Gitea and --list."
      failed+=" $r"
    else
      g DELETE "/repos/$r/push_mirrors/$new" >/dev/null || true
      echo "  FAILED (${result:-no sync within 3 min}); the old, working mirror entry is unchanged"
      failed+=" $r"
    fi
  done < <(jq -r --arg cmd "$cmd" '[.[] | select(.remote_address | test("github\\.com"))] | if $cmd == "swap" then group_by(.remote_address) | map(.[0]) else . end | .[] | [.remote_name, .remote_address, .interval, (.sync_on_commit // false), (.last_update // ""), (.last_error // "")] | @tsv' <<<"$mirrors")
done <<<"$repos"

[[ $found -gt 0 ]] || { echo "no push mirrors to github.com found"; exit 0; }
if [[ $cmd == swap ]]; then
  [[ -z $failed ]] || { echo "not swapped:$failed (check the token's repositories and permissions, then run again)"; exit 1; }
  echo "done: $found mirror(s). Then: scripts/secret-rotation.sh done github-mirror-token, commit."
fi
