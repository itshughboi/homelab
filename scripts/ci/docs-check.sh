#!/usr/bin/env bash
# Run by CI on every PR: keeps the docs honest (docs/Writing-Docs.md).
#
#   scripts/ci/docs-check.sh BASE_SHA     check what this branch changed since it split off BASE_SHA
#   scripts/ci/docs-check.sh --all        report the whole repo (the backlog; never fails)
#
# Fails on, in the Markdown files the branch changed:
#   - a relative link that doesn't exist; a backticked repo path (`scripts/x.sh`) on a line the branch wrote that doesn't
#   - a README.md with a history, changelog, overhaul, incident or retired section (docs/history/)
#   - a hard-wrapped paragraph or list item that the branch added or edited (one line per paragraph)
# and on a path the branch deleted or renamed that a doc still names. Reports, without failing:
#   - each folder the branch changed whose README.md it did not touch ("does the README still fit?")
# docs/audits/, docs/history/, docs/incidents/ and _sunset/ are snapshots of their day: not checked.
# Needs git and python3.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
exec python3 - "$@" <<'PY'
import os, re, subprocess, sys
from urllib.parse import unquote
args = sys.argv[1:]
ALL = args[:1] == ['--all']
base = None if ALL else (args[0] if args else 'origin/main')
def git(*a): return subprocess.run(['git', *a], capture_output=True, text=True, check=True).stdout
SKIP = re.compile(r'(^|/)(_sunset|audits|history|incidents|hugo)/|^docs/hugo/')
TOP = {d for d in os.listdir('.') if os.path.isdir(d) and not d.startswith('.')} | {'.gitea'}
if ALL:
    md = [f for f in git('ls-files', '*.md').split('\n') if f and not SKIP.search(f)]
    added = None; status = []
else:
    status = [l.split('\t') for l in git('diff', '--name-status', '-M', f'{base}...HEAD').split('\n') if l]
    md = [s[-1] for s in status if s[0][0] in 'AMR' and s[-1].endswith('.md') and not SKIP.search(s[-1]) and os.path.exists(s[-1])]
    added = {}
    for f in md:
        lines = set(); n = None
        for l in git('diff', '-U0', f'{base}...HEAD', '--', f).split('\n'):
            m = re.match(r'^@@ -\S+ \+(\d+)(?:,(\d+))? @@', l)
            if m:
                start, cnt = int(m[1]), int(m[2] if m[2] is not None else 1)
                lines.update(range(start, start + cnt))
        added[f] = lines
errors, notes = [], []
LINK = re.compile(r'\]\(([^)\s]+)(?:\s+"[^"]*")?\)')
TICK = re.compile(r'`([^`\s]+)`')
def exists(p, d='.'):
    p = p.split('#')[0].rstrip('/')
    return p == '' or os.path.exists(p) or os.path.exists(os.path.join(d, p))
# Front matter: every note but CLAUDE.md, AGENTS.md and the root README starts with
#   ---
#   tags: [area/<one of AREAS>, type/<one of TYPES>]
#   reviewed: YYYY-MM-DD        (optional: when it was last checked against the repo)
#   ---
# (docs/Writing-Docs.md, "Tags"; Obsidian's Dataview reads them, docs/hugo/sync.sh passes the tags on).
AREAS = {'network', 'dns', 'proxmox', 'athena', 'ansible', 'storage', 'backups', 'security', 'docker',
         'monitoring', 'gitops', 'talos', 'opentofu', 'ci', 'docs', 'planning', 'overview'}
TYPES = {'readme', 'manual', 'guide', 'reference', 'runbook', 'decision', 'incident', 'history', 'audit',
         'retired', 'idea'}
NO_FM = {'CLAUDE.md', 'AGENTS.md', 'README.md'}   # repo-root files only
for f in md:
    d = os.path.dirname(f)
    text = open(f, encoding='utf-8').read()
    lines = text.split('\n')
    fm = 0
    if lines and lines[0] == '---' and '---' in lines[1:]:
        fm = lines.index('---', 1) + 1
    if f not in NO_FM:
        m = re.search(r'^tags:\s*\[([^\]]*)\]\s*$', '\n'.join(lines[:fm]), re.M) if fm else None
        if not m:
            errors.append(f'{f}:1: no front matter with tags: [area/..., type/...] (docs/Writing-Docs.md, "Tags")')
        else:
            tags = [t.strip() for t in m[1].split(',') if t.strip()]
            a = [t for t in tags if t.startswith('area/')]; ty = [t for t in tags if t.startswith('type/')]
            bad = [t for t in tags if not ((t.startswith('area/') and t[5:] in AREAS) or (t.startswith('type/') and t[5:] in TYPES))]
            if len(a) != 1 or len(ty) != 1 or bad:
                errors.append(f'{f}:2: tags need exactly one area/ and one type/ from docs/Writing-Docs.md ("Tags"): {", ".join(tags)}')
    code = False
    for i, l in enumerate(lines, 1):
        if l.lstrip().startswith(('```', '~~~')): code = not code; continue
        if code: continue
        for t in LINK.findall(l):
            if re.match(r'^[a-z]+:|^#|^/|^\{\{', t): continue
            p = os.path.normpath(os.path.join(d, unquote(t.split('#')[0])))   # %20 in a link is a space in the file name
            if not exists(p): errors.append(f'{f}:{i}: link to a path that does not exist: {t}')
        if added is not None and i not in added[f]: continue   # backticked paths: only on lines the branch wrote
        for t in TICK.findall(l):
            t = re.sub(r':\d+(-\d+)?(,\d+(-\d+)?)*$', '', t)
            if '/' not in t or t.split('/')[0] not in TOP or re.search(r'[<>*{}$|]|\.\.\.|…', t): continue
            if not exists(t, d): errors.append(f'{f}:{i}: names a repo path that does not exist: `{t}`')
    if os.path.basename(f) == 'README.md':
        code = False
        for i, l in enumerate(lines, 1):
            if l.lstrip().startswith(('```', '~~~')): code = not code; continue
            if not code and re.match(r'^#{1,6} (history\b|.*\b(overhaul|changelog|change log|incident history|retired)\b)', l, re.I):
                errors.append(f'{f}:{i}: a README holds how it works today; move this section to docs/history/ (docs/Writing-Docs.md): {l.strip()}')
    # hard wraps: a paragraph or list item spread over several lines
    code = False; para = []
    def end():
        if len(para) > 1 and (added is None or any(n in added[f] for n, _ in para)):
            errors.append(f'{f}:{para[0][0]}: hard-wrapped over {len(para)} lines; one line per paragraph or list item')
        para.clear()
    for i, l in enumerate(lines, 1):
        s = l.strip()
        if i <= fm: end(); continue   # front matter
        if s.startswith(('```', '~~~')): end(); code = not code; continue
        if code or not s or s.startswith(('#', '|', '<', '---', '***', '[!', '![')) or re.match(r'^\[[^\]]+\]:', s): end(); continue
        if s.startswith('>'):
            s = s.lstrip('>').strip()
            if not s or s.startswith('[!'): end(); continue
        if re.match(r'^([-*+]|\d+[.)])\s', s): end(); para.append((i, l)); continue
        if para and l.endswith('  '): end()
        para.append((i, l))
    end()
# deleted or renamed paths that docs still name
for s in status:
    if s[0][0] in 'DR' and not s[1].endswith('.md'):
        old = s[1]
        # a file from the repo root is only a name: the same name elsewhere is another file
        if '/' not in old and subprocess.run(['git', 'ls-files', '--', f'*/{old}'], capture_output=True, text=True).stdout.strip(): continue
        hits = subprocess.run(['git', 'grep', '-n', '-F', old, '--', '*.md', ':!**/_sunset/**', ':!docs/audits/**', ':!docs/history/**'], capture_output=True, text=True).stdout.strip()
        for h in hits.split('\n') if hits else []:
            errors.append(f'{h.split(":")[0]}:{h.split(":")[1]}: names {old}, which this branch {"renamed to " + s[2] if s[0][0] == "R" else "deleted"}')
# folders changed without their README
if not ALL:
    changed = [s[-1] for s in status]
    seen = set()
    for c in changed:
        if c.endswith('.md') or SKIP.search(c): continue
        d = os.path.dirname(c)
        while d and not os.path.exists(os.path.join(d, 'README.md')): d = os.path.dirname(d)
        if d and d not in seen:
            seen.add(d)
            if os.path.join(d, 'README.md') not in changed:
                notes.append(f'{d}/README.md: this branch changes {d}/ but not its README. Still accurate?')
for n in notes: print('note:', n)
for e in errors: print(('backlog: ' if ALL else 'error: ') + e)
print(f'{len(md)} Markdown files checked, {len(errors)} problems.')
sys.exit(1 if errors and not ALL else 0)
PY
