#!/usr/bin/env bash
# sops-new.sh <service> KEY [KEY...] : create apps/docker/<service>/.env.sops from values you type
# (hidden, never echoed, never written to disk in plaintext).
#
# Works on any machine with sops, no private key needed: encrypting only uses the recipients'
# PUBLIC keys from .sops.yaml (for apps/docker/ that's Athena's key, which then decrypts it at
# deploy time). Only for a service that has no .env.sops yet: changing an existing one means
# decrypting it, which only Athena can do (`sops apps/docker/<service>/.env.sops` there).
#
#   scripts/sops-new.sh jellyfin JELLYFIN_API_KEY
set -euo pipefail
svc=${1:?usage: sops-new.sh <service> KEY [KEY...]}; shift
[ $# -gt 0 ] || { echo "name at least one KEY"; exit 1; }
cd "$(git rev-parse --show-toplevel)"
rel="apps/docker/$svc/.env.sops"
[ -d "apps/docker/$svc" ] || { echo "no apps/docker/$svc"; exit 1; }
[ ! -e "$rel" ] || { echo "$rel already exists: edit it on Athena (sops $rel)"; exit 1; }
body=""
for k in "$@"; do
  read -rsp "$k: " v; echo
  [ -n "$v" ] || { echo "empty value for $k"; exit 1; }
  body+="$k=$v"$'\n'
done
printf '%s' "$body" | sops --encrypt --input-type dotenv --output-type dotenv --filename-override "$rel" /dev/stdin > "$rel.new"
unset body v
mv "$rel.new" "$rel"
echo "wrote $rel ($# key(s)) - commit it"
