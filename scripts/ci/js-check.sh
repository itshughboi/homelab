#!/usr/bin/env bash
# Run by CI: the browser JavaScript the homelab serves (Homepage's custom.js) must parse, and must not
# use a name that is never defined. That is what blanked the dashboard on 2026-12-17: a variable
# removed in one place, still read in another, so the page threw on every draw. ESLint, pinned, with
# only those two checks (no style rules). Retired code (_sunset/) and old design candidates are not checked.
#
#   bash scripts/ci/js-check.sh        needs node (npx fetches the pinned ESLint)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
mapfile -t files < <(find apps -name '*.js' -not -path '*/_sunset/*' -not -path '*/candidates/*' -not -path '*/node_modules/*' | sort)
((${#files[@]})) || { echo "no JavaScript to check"; exit 0; }
printf 'checking %s\n' "${files[@]}"
# ES modules (they import or export) parse only as modules; the rest are classic scripts.
modules=() plain=()
for f in "${files[@]}"; do if grep -qE '^(import|export) ' "$f"; then modules+=("$f"); else plain+=("$f"); fi; done
lint() { npx --yes eslint@8.57.1 --no-eslintrc --env browser,es2022 --parser-options ecmaVersion:2022 --rule 'no-undef: error' "$@"; }
((${#plain[@]} == 0)) || lint "${plain[@]}"
((${#modules[@]} == 0)) || lint --parser-options sourceType:module "${modules[@]}"
echo "ok: ${#files[@]} file(s) parse, and every name they use is defined"
