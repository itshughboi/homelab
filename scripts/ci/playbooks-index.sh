#!/usr/bin/env bash
# playbooks-index.sh: every live playbook under ansible/playbooks/ has a row in
# ansible/playbooks/README.md (its index table), and every row points at a playbook that exists.
# Same idea as scripts-index.sh. Run by CI (in the Ansible Lint job) and by hand; exits 1 and
# names what is wrong. A playbook is a YAML file outside _sunset/ and outside role-style
# folders with a hosts: key (anywhere: a long header comment must not hide a playbook; task files
# have no hosts: key).
# Also: every playbook is a Semaphore template (ansible/semaphore/templates.json) or is listed with
# its reason in ansible/semaphore/no-template.tsv, and both files only name playbooks that exist.
set -euo pipefail
cd "$(dirname "$0")/../.."
idx=ansible/playbooks/README.md
mapfile -t books < <(git ls-files 'ansible/playbooks/*.yaml' | grep -vE '/(_sunset|files|templates|vars|tasks|handlers|defaults|group_vars|host_vars|roles)/' \
  | while read -r f; do grep -qE '^\s*-?\s*(hosts|(ansible\.builtin\.)?import_playbook):' "$f" && echo "${f#ansible/playbooks/}"; done | sort)
mapfile -t rows < <(grep -oE '^\| \[`[^`]+`\]' "$idx" | sed 's/^| \[`//; s/`\]$//' | sort)
bad=0
while IFS= read -r p; do [[ -n $p ]] && { echo "no row in $idx: ansible/playbooks/$p"; bad=1; }; done < <(comm -23 <(printf '%s\n' "${books[@]}") <(printf '%s\n' "${rows[@]}"))
while IFS= read -r p; do [[ -n $p ]] && { echo "row points at a missing playbook: $p"; bad=1; }; done < <(comm -13 <(printf '%s\n' "${books[@]}") <(printf '%s\n' "${rows[@]}"))
if [[ $bad == 1 ]]; then echo "::error::fix the index table in $idx (a playbook moved to _sunset/ loses its row)"; exit 1; fi
tpl=ansible/semaphore/templates.json; skip=ansible/semaphore/no-template.tsv
mapfile -t covered < <({ jq -r '.[].playbook' "$tpl"; grep -v '^#' "$skip" | cut -f1 | grep .; } | sed 's#^ansible/playbooks/##' | sort -u)
while IFS= read -r p; do [[ -n $p ]] && { echo "neither a Semaphore template nor in $skip: ansible/playbooks/$p"; bad=1; }; done < <(comm -23 <(printf '%s\n' "${books[@]}") <(printf '%s\n' "${covered[@]}"))
while IFS= read -r p; do [[ -n $p ]] && { echo "$tpl or $skip names a missing playbook: $p"; bad=1; }; done < <(comm -13 <(printf '%s\n' "${books[@]}") <(printf '%s\n' "${covered[@]}"))
if [[ $bad == 1 ]]; then echo "::error::add a template to $tpl (then scripts/semaphore-templates.sh --apply after the merge), or a line with the reason to $skip"; exit 1; fi
echo "all ${#books[@]} playbooks are in the index, and each is a Semaphore template or listed in $skip"
