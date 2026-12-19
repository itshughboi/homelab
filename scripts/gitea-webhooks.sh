#!/usr/bin/env bash
# Webhooks as code: .gitea/webhooks.tsv is the list of webhooks this repo should have.
#
#   scripts/gitea-webhooks.sh            compare .gitea/webhooks.tsv with Gitea (changes nothing)
#   scripts/gitea-webhooks.sh --apply    create missing hooks, change the URL, events or branch filter of the
#                                        ones that differ (a hook is matched by its type)
#
# Hooks in Gitea but not in the file are reported, never deleted. Token: scripts/gitea-lib.sh. Needs curl and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
cmd=${1:-look}
case $cmd in look|--apply) ;; *) sed -n '2,9p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
# shellcheck source=scripts/gitea-lib.sh
. scripts/gitea-lib.sh
trap 'unset TOK' EXIT
live=$(api GET "/hooks?limit=50")
types=()
while IFS=$'\t' read -r type url events branch _; do
  [[ -z $type || $type == \#* ]] && continue
  types+=("$type")
  want=$(jq -cn --arg t "$type" --arg u "$url" --arg e "$events" --arg b "$branch" \
    '{type:$t, active:true, events:($e|split(",")), branch_filter:$b, config:{url:$u, content_type:"json"}}')
  cur=$(jq -c --arg t "$type" '[.[] | select(.type == $t)][0] // empty' <<<"$live")
  if [[ -z $cur ]]; then
    echo "missing  $type $url"
    if [[ $cmd == --apply ]]; then api POST /hooks "$want" >/dev/null && echo "         created"; fi
    continue
  fi
  have=$(jq -c '{u:.config.url, e:(.events|sort), b:.branch_filter, a:.active}' <<<"$cur")
  need=$(jq -c '{u:.config.url, e:(.events|sort), b:.branch_filter, a:.active}' <<<"$want")
  if [[ $have == "$need" ]]; then echo "ok       $type $url"; continue; fi
  echo "differs  $type: $(jq -r '.u' <<<"$have") -> $url"
  if [[ $cmd == --apply ]]; then
    id=$(jq -r .id <<<"$cur")
    api PATCH "/hooks/$id" "$(jq -c 'del(.type)' <<<"$want")" >/dev/null && echo "         changed"
  fi
done < .gitea/webhooks.tsv
jq -r '.[] | "\(.type)\t\(.config.url)"' <<<"$live" | while IFS=$'\t' read -r t u; do
  printf '%s\n' "${types[@]}" | grep -qxF "$t" || echo "extra    $t $u (in Gitea, not in .gitea/webhooks.tsv; left alone)"
done
