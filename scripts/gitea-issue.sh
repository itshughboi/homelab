#!/usr/bin/env bash
# Issues in this repo from the command line, so a decision made in a terminal session ends up on
# the issue it belongs to. The text comes from a file, or from stdin with "-".
#
#   scripts/gitea-issue.sh new "Title" body.md [area/x,bug]
#                                                   create an issue (skipped if an issue with
#                                                   exactly that title exists, open or closed).
#                                                   Give it its labels: an issue without one is
#                                                   hard to find again (twenty were, 2026-12-14)
#   scripts/gitea-issue.sh comment 96 note.md       add a comment
#   scripts/gitea-issue.sh close 96 [note.md]       close, with an optional last comment
#   echo "Done in #347." | scripts/gitea-issue.sh close 96 -
#
# Token: scripts/gitea-lib.sh (keychain, GITEA_TOKEN or a hidden prompt). Needs curl and jq.
set -euo pipefail
cmd=${1:-}; [[ $cmd == new || $cmd == comment || $cmd == close ]] || { sed -n '2,14p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
text() { if [[ $1 == - ]]; then cat; else cat -- "$1"; fi; }
# Read the text before the token is asked for: both may want the terminal.
case $cmd in
  new)     title=${2:?new needs a title}; body=$(text "${3:?new needs a file or -}"); labels=${4:-} ;;
  comment) num=${2:?comment needs an issue number}; body=$(text "${3:?comment needs a file or -}") ;;
  close)   num=${2:?close needs an issue number}; body=""; [[ -n ${3:-} ]] && body=$(text "$3") ;;
esac
# shellcheck source=scripts/gitea-lib.sh
. "$(dirname "$0")/gitea-lib.sh"
trap 'unset TOK' EXIT
case $cmd in
  new)
    word=$(tr -cs 'A-Za-z0-9' '\n' <<<"$title" | awk 'length > 5' | head -1)
    if api GET "/issues?state=all&type=issues&limit=50&q=${word:-x}" | jq -e --arg t "$title" 'any(.[]; .title == $t)' >/dev/null; then
      echo "exists already: $title"; exit 0
    fi
    ids='[]'
    if [[ -n $labels ]]; then   # names -> the numbers the API wants; an unknown name stops it before anything is created
      ids=$(api GET "/labels?limit=50" | jq -c --arg want "$labels" '($want | split(",")) as $w | ($w - [.[].name]) as $missing
        | if ($missing | length) > 0 then error("no such label: " + ($missing | join(", "))) else [.[] | select(.name as $n | $w | index($n)) | .id] end') ||
        { echo "labels are in .gitea/labels.tsv (scripts/gitea-labels.sh)"; exit 1; }
    else
      echo "note: no labels given (4th argument, e.g. area/storage,enhancement)" >&2
    fi
    api POST /issues "$(jq -n --arg t "$title" --arg b "$body" --argjson l "$ids" '{title: $t, body: $b, labels: $l}')" | jq -r '"#\(.number)  \(.title)\n    \(.html_url)"' ;;
  comment)
    api POST "/issues/$num/comments" "$(jq -n --arg b "$body" '{body: $b}')" >/dev/null; echo "commented #$num" ;;
  close)
    [[ -z $body ]] || { api POST "/issues/$num/comments" "$(jq -n --arg b "$body" '{body: $b}')" >/dev/null; echo "commented #$num"; }
    api PATCH "/issues/$num" '{"state":"closed"}' >/dev/null; echo "closed #$num" ;;
esac
