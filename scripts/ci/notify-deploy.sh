#!/usr/bin/env bash
# notify-deploy.sh: after a deploy or config apply on main succeeded, tell ntfy (topic "ci", the same
# topic as every CI failure: one place for everything CI does; failures come with high priority).
# Run by merge-watch on Athena after deploy-on-merge.sh and apply-on-merge.sh, so every merge that deploys
# something ends with a notice that it is live. Merges that deploy nothing (a playbook, a script)
# never reach this step: playbooks are run by hand from Semaphore, never on merge.
#
#   scripts/ci/notify-deploy.sh "Docker deploy"     (KIND: shown in the title)
#
# The notice names the pull request and who merged it (Renovate's automerges included); a push to
# main without a pull request is named by its commit. Needs: GITHUB_TOKEN (the job's own token,
# read access is enough), GITHUB_SERVER_URL, GITHUB_REPOSITORY, GITHUB_SHA, curl, jq. Never fails
# the job: a missed notice is not a failed deploy.
set -uo pipefail
KIND=${1:-Deploy}
api="${GITHUB_SERVER_URL%/}/api/v1/repos/${GITHUB_REPOSITORY}"
# The token on stdin, not an argument; none: ask without a login.
auth=""; [[ -z ${GITHUB_TOKEN:-} ]] || auth="Authorization: token ${GITHUB_TOKEN}"
if pr=$(printf '%s\n' "$auth" | curl -fsS -m 15 -H @- "$api/commits/${GITHUB_SHA}/pull" 2>/dev/null); then
  by=$(jq -r '.merged_by.login // "?"' <<<"$pr")
  num=$(jq -r '.number' <<<"$pr"); title=$(jq -r '.title' <<<"$pr"); url=$(jq -r '.html_url' <<<"$pr")
  head="${KIND} done: #${num} ${title}"
  body="${title} (#${num}) is live on main (${GITHUB_SHA::8}), merged by ${by}. Tap to open the PR."
else
  title=$(git log -1 --format=%s "${GITHUB_SHA}" 2>/dev/null || echo "${GITHUB_SHA::8}")
  url="${GITHUB_SERVER_URL%/}/${GITHUB_REPOSITORY}/commit/${GITHUB_SHA}"
  head="${KIND} done: ${title}"
  body="${title} is live on main (${GITHUB_SHA::8}, pushed without a pull request). Tap to open the commit."
fi
# NTFY_TOKEN: sender "ci", exported by merge-watch (apps/docker/ntfy/senders.tsv); on stdin, not an argument.
printf 'Authorization: Bearer %s\n' "${NTFY_TOKEN:-}" | curl -sf -m 15 -H @- -H "Title: ${head}" -H "Tags: white_check_mark" -H "Click: ${url}" -d "${body}" \
  https://ntfy.hughboi.cc/ci >/dev/null && echo "ntfy: notified" || echo "ntfy: could not post (ignored)"
exit 0
