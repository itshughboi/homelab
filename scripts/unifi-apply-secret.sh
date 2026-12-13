#!/usr/bin/env bash
# Stores the UniFi admin login that the pipeline applies with (the local account homelab-api),
# encrypted, in network/unifi/apply-secrets.sops.yaml. Asks for the password (hidden); nothing is
# printed or written in plaintext. Encrypting only needs the public key in .sops.yaml, so this runs
# on the Mac; only Athena (the homelab age key) can decrypt the file, and Athena is where the apply
# runs (ansible/playbooks/ubuntu/unifi-apply). Run again after changing the account's password.
set -euo pipefail
cd "$(dirname "$0")/.."
REL=network/unifi/apply-secrets.sops.yaml
U=${UNIFI_USER:-homelab-api}
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
printf 'Password of the UniFi account %s: ' "$U" >&2; read -rs P; echo >&2
[[ -n $P ]] || { echo "empty password. Nothing was written."; exit 1; }
# Try the login before storing it (either kind of controller: scripts/unifi-login.sh).
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
unifi_session "$U" "$P" || { unset P; echo "UniFi refused that login. Nothing was written."; exit 1; }
unifi_logout
jq -n --arg u "$U" --arg p "$P" '{unifi_apply_user: $u, unifi_apply_password: $p}' \
  | sops --encrypt --input-type json --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset P
mv "$REL.new" "$REL"
echo "wrote $REL (encrypted): commit it"
