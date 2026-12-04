#!/usr/bin/env bash
# Labels as code: .gitea/labels.tsv is the list of labels this repo should have.
#
#   scripts/gitea-labels.sh                 compare .gitea/labels.tsv with Gitea (changes nothing)
#   scripts/gitea-labels.sh --apply         create missing labels, fix colour and description
#   scripts/gitea-labels.sh --prune         delete labels that are in Gitea but not in .gitea/labels.tsv:
#                                           lists them with how many issues/PRs carry each, then asks
#   scripts/gitea-labels.sh issues          every issue, open and closed, with its labels, into
#                                           talos/lab/rendered/issues-new/issues.tsv (gitignored)
#   scripts/gitea-labels.sh assign FILE     add labels to issues. FILE: issue-number<TAB>label,label
#                                           Labels are only added, never removed.
#
# Only --prune deletes, and only after a yes. Token: scripts/gitea-lib.sh. Needs curl and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
cmd=${1:-look}
case $cmd in look|--apply|--prune|issues|assign) ;; *) sed -n '2,13p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
[[ $cmd != assign ]] || [[ -f ${2:-} ]] || { echo "assign needs a file: issue-number<TAB>label,label"; exit 2; }
# shellcheck source=scripts/gitea-lib.sh
. scripts/gitea-lib.sh
trap 'unset TOK' EXIT
live=$(api GET "/labels?limit=200")
case $cmd in
  look|--apply)
    while IFS=$'\t' read -r name color desc; do
      [[ -z $name || $name == \#* ]] && continue
      cur=$(jq -c --arg n "$name" '.[] | select(.name == $n)' <<<"$live")
      if [[ -z $cur ]]; then
        echo "missing  $name"
        [[ $cmd == --apply ]] && api POST /labels "$(jq -n --arg n "$name" --arg c "$color" --arg d "$desc" '{name:$n, color:$c, description:$d}')" >/dev/null && echo "         created"
      elif [[ $(jq -r '.color | ascii_downcase | ltrimstr("#")' <<<"$cur") != "${color#\#}" || $(jq -r .description <<<"$cur") != "$desc" ]]; then
        echo "differs  $name"
        [[ $cmd == --apply ]] && api PATCH "/labels/$(jq -r .id <<<"$cur")" "$(jq -n --arg c "$color" --arg d "$desc" '{color:$c, description:$d}')" >/dev/null && echo "         updated"
      else
        echo "ok       $name"
      fi
    done < .gitea/labels.tsv
    jq -r '.[].name' <<<"$live" | grep -vxF -f <(grep -v '^#' .gitea/labels.tsv | cut -f1) | sed 's/^/extra    /; s/$/  (in Gitea, not in .gitea\/labels.tsv; --prune deletes it)/' || true ;;
  --prune)
    extra=$(jq -r '.[].name' <<<"$live" | grep -vxF -f <(grep -v '^#' .gitea/labels.tsv | cut -f1) || true)
    [[ -n $extra ]] || { echo "nothing to delete: Gitea has only the labels in .gitea/labels.tsv"; exit 0; }
    while IFS= read -r name; do
      n=$(api GET "/issues?state=all&limit=50&labels=$(jq -rn --arg n "$name" '$n|@uri')" | jq length)
      echo "delete   $name  (on $n issues/PRs$([[ $n == 50 ]] && echo ' or more'))"
    done <<<"$extra"
    read -rp "Delete these labels from Gitea? They also come off those issues and PRs. [y/N] " ok </dev/tty
    [[ $ok == [yY] ]] || { echo "nothing deleted"; exit 0; }
    while IFS= read -r name; do
      id=$(jq -r --arg n "$name" '.[] | select(.name == $n) | .id' <<<"$live")
      api DELETE "/labels/$id" >/dev/null && echo "deleted  $name"
    done <<<"$extra" ;;
  issues)
    out=talos/lab/rendered/issues-new/issues.tsv; mkdir -p "$(dirname "$out")"
    : > "$out"; page=1
    while :; do
      batch=$(api GET "/issues?state=all&type=issues&limit=50&page=$page")
      [[ $(jq length <<<"$batch") -gt 0 ]] || break
      jq -r '.[] | [.number, .state, ([.labels[].name] | join(",")), .title] | @tsv' <<<"$batch" >> "$out"
      page=$((page + 1))
    done
    echo "$(wc -l < "$out" | tr -d ' ') issues in $out" ;;
  assign)
    while IFS=$'\t' read -r num labels; do
      [[ -z $num || $num == \#* ]] && continue
      ids=$(jq -c --arg l "$labels" '[ ($l | split(",") | map(gsub("^ +| +$"; ""))) as $want | .[] | select(.name as $n | $want | index($n)) | .id ]' <<<"$live")
      want=$(tr ',' '\n' <<<"$labels" | grep -c .)
      [[ $(jq length <<<"$ids") -eq $want ]] || { echo "#$num: a label in '$labels' does not exist (run --apply first); skipped"; continue; }
      api POST "/issues/$num/labels" "$(jq -n --argjson i "$ids" '{labels:$i}')" >/dev/null && echo "#$num  + $labels"
    done < "$2" ;;
esac
