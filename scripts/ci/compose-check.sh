#!/usr/bin/env bash
# compose-check.sh: `docker compose config` on every live Docker service (apps/docker, not _sunset/).
# Catches what a merge would otherwise only show at deploy time: broken YAML, unknown keys, bad
# `extends`, wrong types. Secrets aren't needed: a missing `.env` is replaced by an empty one for the
# check (CI's checkout is thrown away), so unset variables just render empty.
# Usage: scripts/ci/compose-check.sh   (from the repo root; needs the docker CLI with compose)
set -uo pipefail
fail=0; n=0
while read -r f; do
  d=$(dirname "$f"); n=$((n + 1))
  made=""
  if grep -q -E '^\s+env_file' "$f" && [ ! -e "$d/.env" ]; then : > "$d/.env"; made=1; fi
  if out=$(docker compose -f "$f" --project-directory "$d" config -q 2>&1); then
    echo "ok    ${d#apps/docker/}"
  else
    echo "FAIL  ${d#apps/docker/}"; echo "$out" | grep -v -i 'variable is not set' | sed 's/^/      /'; fail=1
  fi
  [ -n "$made" ] && rm -f "$d/.env"
done < <(find apps/docker -name compose.yaml -not -path '*/_sunset/*' | sort)
echo "$n compose files checked"
exit $fail
