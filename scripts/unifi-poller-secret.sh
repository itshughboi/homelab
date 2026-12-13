#!/usr/bin/env bash
# Stores the login unpoller reads the UniFi controller with (the view-only local account
# unifi-poller), encrypted, in network/unifi/poller-secrets.sops.yaml. Asks for the password (hidden)
# and tries the login first; nothing is printed or written in plaintext. Encrypting only needs the
# public key in .sops.yaml, so this runs on the Mac; only Athena can decrypt the file, and that is
# where ansible/playbooks/ubuntu/unifi-poller reads it. Run again after changing the password.
# Which controller the login is tried on: UNIFI_URL, as for every unifi script (scripts/unifi-login.sh).
set -euo pipefail
cd "$(dirname "$0")/.."
REL=network/unifi/poller-secrets.sops.yaml
U=${UNIFI_USER:-unifi-poller}
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
printf 'Password of the UniFi account %s: ' "$U" >&2; read -rs P; echo >&2
[[ -n $P ]] || { echo "empty password. Nothing was written."; exit 1; }
BASE=${UNIFI_URL:-https://unifi.hughboi.cc}; JAR=$(mktemp); trap 'rm -f "$JAR"' EXIT
# shellcheck source=scripts/unifi-login.sh
. scripts/unifi-login.sh
unifi_session "$U" "$P" || { unset P; echo "UniFi refused that login. Nothing was written."; exit 1; }
unifi_logout
jq -n --arg u "$U" --arg p "$P" '{unifi_poller_user: $u, unifi_poller_password: $p}' \
  | sops --encrypt --input-type json --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset P
mv "$REL.new" "$REL"
echo "wrote $REL (encrypted): commit it"
