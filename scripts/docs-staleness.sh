#!/usr/bin/env bash
# Which READMEs may be out of date: for every README.md (not in _sunset/ or docs/), how many commits
# changed its folder (Markdown aside) since the README itself last changed. A high number is a hint
# to read it again, not proof it's wrong (docs/Writing-Docs.md).
#
#   scripts/docs-staleness.sh             the list, worst first: READMEs with 3 or more such commits
#   scripts/docs-staleness.sh --min 1     every README with at least one
#
# Read-only, one pass over the history. The monthly run in .gitea/workflows/scheduled.yaml prints
# it and opens an issue when the list isn't empty. Needs git and python3.
set -euo pipefail
min=3; [[ ${1:-} == --min ]] && min=${2:?--min needs a number}
cd "$(git rev-parse --show-toplevel)"
exec python3 - "$min" <<'PY'
import os, subprocess, sys
mn = int(sys.argv[1])
def git(*a): return subprocess.run(["git", *a], capture_output=True, text=True, check=True).stdout
readmes = [r for r in git("ls-files", "*README.md").split() if "/" in r and "_sunset/" not in r and not r.startswith("docs/")]
dirs = {os.path.dirname(r): r for r in readmes}
count = dict.fromkeys(dirs, 0); last = {}
def commit(cdate, files):
    touched = set()
    for f in files:
        d = os.path.dirname(f)
        while d:
            if d in dirs and d not in last:
                if f == dirs[d]: last[d] = cdate
                elif not f.endswith(".md"): touched.add(d)
            d = os.path.dirname(d)
    for d in touched:
        if d not in last: count[d] += 1
# newest first: count a folder's commits until the commit that last touched its README
cdate, files = None, []
for line in git("log", "--no-merges", "--format=@%cs", "--name-only", "HEAD").splitlines():
    if line.startswith("@"):
        if cdate: commit(cdate, files)
        cdate, files = line[1:], []
    elif line:
        files.append(line)
if cdate: commit(cdate, files)
rows = sorted(((n, d) for d, n in count.items() if n >= mn), reverse=True)
for n, d in rows:
    print(f"{n:4d}  {dirs[d]}  (README last changed {last.get(d, 'never')})")
PY
