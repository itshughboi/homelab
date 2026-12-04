#!/usr/bin/env bash
# Run on your Mac. Gives Vaultwarden its Pocket ID client secret, without the secret ever being shown:
#   1. Pocket ID API (key from the keychain, service pocket-id-api): new secret for the
#      "Vaultwarden" OIDC client (any old secret stops working; SSO wasn't using it yet)
#   2. ssh to Athena (has the age key): scripts/sops-set.sh puts it into
#      apps/docker/vaultwarden/.env.sops as SSO_CLIENT_SECRET, secret passed on stdin
#   3. copies the re-encrypted file back here and resets Athena's checkout (it must stay clean for
#      deploys); then commit apps/docker/vaultwarden/.env.sops on a branch -> PR -> merge = deployed
set -euo pipefail
REPO="$(git -C "$(dirname "$0")" rev-parse --show-toplevel)"
REL=apps/docker/vaultwarden/.env.sops
ATHENA=hughboi@10.10.10.8
KEY=$(security find-generic-password -s pocket-id-api -w)
api() { curl -sS --fail-with-body -m 20 -X "$1" -H "X-API-KEY: $KEY" "https://pocket.hughboi.cc/api$2"; }
id=$(api GET "/oidc/clients?pagination%5Blimit%5D=100" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d)
print(next(c["id"] for c in items if c["name"] == "Vaultwarden"))')
scp -q "$REPO/scripts/sops-set.sh" "$ATHENA:/tmp/sops-set.sh"
api POST "/oidc/clients/$id/secret" | python3 -c 'import json, sys; print(json.load(sys.stdin)["secret"])' \
  | ssh -o BatchMode=yes "$ATHENA" "cd ~/homelab && git pull -q --ff-only && bash /tmp/sops-set.sh vaultwarden SSO_CLIENT_SECRET; rm -f /tmp/sops-set.sh"
scp -q "$ATHENA:homelab/$REL" "$REPO/$REL"
ssh -o BatchMode=yes "$ATHENA" "cd ~/homelab && git checkout -- $REL"
unset KEY
echo "done: $REL updated here (SSO_CLIENT_SECRET); Athena's checkout reset - commit it"
