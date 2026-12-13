#!/usr/bin/env bash
# merge-watch-token.sh: store the Semaphore API token that scripts/merge-watch.sh uses on Athena,
# in ansible/semaphore/merge-watch.sops.yaml. Run on the Mac, from anywhere in the repo.
# Make the token in Semaphore first (user menu -> API Tokens). It is read at a hidden prompt, never
# printed and never an argument. Then commit the file. To rotate: make a new token, run this again,
# merge, and delete the old token in Semaphore.
# Needs sops and the homelab age key's public half (.sops.yaml).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
REL=ansible/semaphore/merge-watch.sops.yaml
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
printf 'Semaphore API token for merge-watch: ' >&2; read -rs TOK; echo >&2
[[ ${#TOK} -ge 20 ]] || { echo "that does not look like a Semaphore token"; exit 1; }
printf 'semaphore_api_token: "%s"\n' "$TOK" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$PWD/$REL" /dev/stdin > "$REL.new"
unset TOK
mv "$REL.new" "$REL"
echo "stored in $REL (encrypted). Commit it: git add $REL"
