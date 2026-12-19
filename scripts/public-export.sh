#!/usr/bin/env bash
# public-export.sh: build the public copy of this repo (github.com/itshughboi/homelab) in a folder, and check it.
#
#   scripts/public-export.sh OUTDIR            export the last commit (HEAD) through public/allowlist.txt, then check
#   scripts/public-export.sh --check OUTDIR    only check an existing export
#
# Only committed files go out, never what is unsaved in the working tree. What goes out is decided by
# public/allowlist.txt (a new folder stays private until it is listed there). The export is refused (exit 1,
# nothing to publish) when: gitleaks finds a secret, a file name looks like a secret (.sops, .age, .env, keys,
# state), or a file contains a line of public/forbidden.txt (work and personal details, key material).
# Inside a published file, the lines from a comment line "private:start" through the next comment line
# "private:end" are left out (a route or a tile for something personal in an otherwise public file).
# Names in public/rename.txt are replaced in every published text file (a private name for something
# that is otherwise fine to show); the forbidden list then proves none is left.
# The README gets public/banner.md on top. public/ itself is never published.
# Run every 6 hours by .gitea/workflows/public-mirror.yaml, and on every PR by CI (public-copy), so a
# private name is caught before the merge; run it by hand to see exactly what would be public.
# Needs git, gitleaks and perl.
set -euo pipefail
cd "$(dirname "$0")/.."
check_only=false
[[ ${1:-} == --check ]] && { check_only=true; shift; }
out=${1:?usage: scripts/public-export.sh [--check] OUTDIR}

if ! $check_only; then
  if [[ -e $out && -n $(ls -A "$out" 2>/dev/null) ]]; then echo "$out exists and is not empty: pick a new folder"; exit 2; fi
  mkdir -p "$out"
  inc=(); exc=()
  while IFS= read -r line || [[ -n $line ]]; do
    line=${line%"${line##*[![:space:]]}"}               # trailing spaces
    [[ -z $line || $line == \#* ]] && continue
    if [[ $line == !* ]]; then exc+=("${line#!}"); else inc+=("$line"); fi
  done < public/allowlist.txt
  list=$(mktemp); trap 'rm -f "$list"' EXIT
  while IFS= read -r f; do
    [[ $f == public/* ]] && continue
    keep=false
    # $p is unquoted on purpose: it is a pattern, and * spans folders
    # shellcheck disable=SC2053
    for p in "${inc[@]}"; do [[ $f == $p ]] && { keep=true; break; }; done
    $keep || continue
    # shellcheck disable=SC2053
    for p in "${exc[@]}"; do [[ $f == $p ]] && { keep=false; break; }; done
    $keep && printf '%s\n' "$f" >> "$list"
  done < <(git ls-tree -r --name-only HEAD)
  [[ -s $list ]] || { echo "nothing matched public/allowlist.txt"; exit 1; }
  tr '\n' '\0' < "$list" | xargs -0 git archive --format=tar HEAD -- | tar -xf - -C "$out"
  # Private blocks: comment lines (# or //) that say private:start ... private:end, and everything between
  marker='^[[:space:]]*(#|//)[[:space:]]*private:'
  while IFS= read -r f; do
    awk -v m="$marker" '$0 ~ m "start" {skip=1} !skip {print} $0 ~ m "end" {skip=0}' "$out/$f" > "$out/$f.strip"
    cat "$out/$f.strip" > "$out/$f"; rm -f "$out/$f.strip"       # cat keeps the file's mode
  done < <(cd "$out" && grep -rlIE "${marker}start" . || true)
  # Renames: public/rename.txt, one rule per line, "pattern<TAB>replacement". The pattern is a Perl
  # regular expression, matched without regard to case; the replacement is plain text. In file order.
  if [[ -f public/rename.txt ]]; then
    command -v perl >/dev/null || { echo "perl is not installed (public/rename.txt needs it)"; exit 1; }
    while IFS=$'\t' read -r from to || [[ -n $from ]]; do
      [[ -z $from || $from == \#* ]] && continue
      while IFS= read -r f; do
        FROM=$from TO=$to perl -pi -e 's/$ENV{FROM}/$ENV{TO}/gi' "$out/$f"
      done < <(cd "$out" && find . -type f -exec env FROM="$from" perl -ne 'BEGIN { $/ = undef } print "$ARGV\n" if -T $ARGV && /$ENV{FROM}/i' {} +)
    done < public/rename.txt
  fi
  sha=$(git rev-parse --short=8 HEAD); day=$(git log -1 --format=%cs HEAD)
  if [[ -f $out/README.md ]]; then
    { sed -e "s/@SHA@/$sha/" -e "s/@DATE@/$day/" public/banner.md; cat "$out/README.md"; } > "$out/README.md.new"
    mv "$out/README.md.new" "$out/README.md"
  fi
  echo "exported $(wc -l < "$list" | tr -d ' ') files from $sha to $out"
fi

# ---- checks: any hit refuses the whole export ----
fail=0
names=$(cd "$out" && find . -type f | sed 's|^\./||' \
  | grep -E '\.sops(\.|$)|\.age$|(^|/)\.env($|\.)|\.(pem|key|p12|pfx|ovpn)$|tfstate|(^|/)(kubeconfig|talosconfig)$|(^|/)id_(rsa|ed25519|ecdsa)$' \
  | grep -vE '\.example$' || true)
if [[ -n $names ]]; then echo "REFUSED: file names that look like secrets:"; echo "$names" | sed 's/^/  /'; fail=1; fi

pats=$(grep -vE '^\s*(#|$)' public/forbidden.txt)
hits=$(grep -rInEi -f <(printf '%s\n' "$pats") "$out" 2>/dev/null | sed "s|^$out/||" | cut -c1-160 || true)
if [[ -n $hits ]]; then echo "REFUSED: text from public/forbidden.txt:"; echo "$hits" | sed 's/^/  /'; fail=1; fi

command -v gitleaks >/dev/null || { echo "REFUSED: gitleaks is not installed (brew install gitleaks)"; exit 1; }
cfg=(); [[ -f .gitleaks.toml ]] && cfg=(--config .gitleaks.toml)
if gitleaks dir --help >/dev/null 2>&1; then gl=(gitleaks dir "$out"); else gl=(gitleaks detect --no-git --source "$out"); fi
if ! "${gl[@]}" "${cfg[@]}" --redact --no-banner --log-level warn; then echo "REFUSED: gitleaks found something (above)"; fail=1; fi

if [[ $fail != 0 ]]; then echo "nothing may be published from $out"; exit 1; fi
echo "checks passed: $out is safe to publish"
