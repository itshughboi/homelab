#!/usr/bin/env bash
# scripts-index.sh: every script under scripts/ must be listed in scripts/README.md (its index
# table). A script nobody can find is a script that gets written twice. Run by CI (in the
# ShellCheck job) and by hand; exits 1 and names what is missing.
set -euo pipefail
cd "$(dirname "$0")/../.."
missing=0
while IFS= read -r f; do
  grep -qF "\`${f#scripts/}\`" scripts/README.md || { echo "not in scripts/README.md: $f"; missing=1; }
done < <(git ls-files 'scripts/*.sh' 'scripts/*.py' 'scripts/**/*.sh' 'scripts/**/*.py' | sort -u)
if [[ $missing == 1 ]]; then echo "::error::add the script(s) above to the index table in scripts/README.md"; exit 1; fi
echo "every script under scripts/ is in the index"
