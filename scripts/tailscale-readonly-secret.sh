#!/usr/bin/env bash
# Stores the read-only Tailscale OAuth client that scripts/config-drift.sh logs in with, encrypted,
# in network/tailscale/secrets.sops.yaml. Asks for the client ID and the secret (hidden); nothing
# is printed or written in plaintext. Encrypting only needs the public key in .sops.yaml, so this
# runs on the Mac; only Athena (the homelab age key) can decrypt the file.
#
# The client, made once in the Tailscale admin console (Settings -> Trust credentials -> OAuth):
#   name "homelab-readonly", scopes Policy File: Read, Devices Core: Read, Devices Routes: Read,
#   DNS: Read, nothing with Write. It can look at the policy, the device list and the DNS
#   settings and change nothing.
# Run again to replace it (after creating a new client and revoking the old one).
set -euo pipefail
cd "$(dirname "$0")/.."
REL=network/tailscale/secrets.sops.yaml
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
printf 'ID of the OAuth client homelab-readonly: ' >&2; read -r ID
printf 'Its secret: ' >&2; read -rs SEC; echo >&2
[[ -n $ID && $SEC == tskey-client-"$ID"-* ]] || { unset SEC; echo "that secret does not belong to client $ID (a secret starts with tskey-client-<ID>-). Nothing was written."; exit 1; }
printf 'tailscale_readonly_client_id: "%s"\ntailscale_readonly_client_secret: "%s"\n' "$ID" "$SEC" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset SEC
mv "$REL.new" "$REL"
echo "wrote $REL (encrypted): commit it"
