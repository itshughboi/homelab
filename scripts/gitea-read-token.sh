#!/usr/bin/env bash
# gitea-read-token.sh: make the read-only Gitea token merge-watch reads CI's result with, and store it
# in ansible/semaphore/gitea-read.sops.yaml. Run on the Mac, from anywhere in the repo.
#
# Gitea itself makes the token (its command line on Athena, scope read:repository: it can read the
# owner's repositories and change nothing). It goes from there straight into sops: never printed,
# never an argument. Then commit the file. To rotate: run this again, merge, and delete the older
# merge-watch-<date> token in Gitea (Settings, Applications).
# Needs ssh to Athena (SSH_KEY, default ~/.ssh/homelab-mac_id_ed25519), sops, and the age keys'
# public halves (.sops.yaml).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
REL=ansible/semaphore/gitea-read.sops.yaml
NAME=merge-watch-$(date +%Y-%m-%d-%H%M)
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
trap 'rm -f "$REL.new"' EXIT
TOK=$(ssh -i "$KEY" -o BatchMode=yes hughboi@10.10.10.8 \
  "sudo docker exec -u git gitea gitea admin user generate-access-token --username hughboi --token-name $NAME --scopes read:repository --raw" | tail -1 | tr -d '\r\n')
[[ $TOK =~ ^[0-9a-f]{40}$ ]] || { echo "Gitea did not answer with a token"; exit 1; }
printf 'gitea_read_token: "%s"\n' "$TOK" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$PWD/$REL" /dev/stdin > "$REL.new"
unset TOK
mv "$REL.new" "$REL"
echo "token $NAME stored in $REL (encrypted). Commit it: git add $REL"
