#!/usr/bin/env bash
# Stores the Tailscale OAuth client that the pipeline applies with (homelab-policy: Policy File
# write, DNS write), encrypted, in network/tailscale/apply-secrets.sops.yaml. Asks for the secret
# (hidden); nothing is printed or written in plaintext. Encrypting only needs the public key in
# .sops.yaml, so this runs on the Mac; only Athena (the homelab age key) can decrypt the file,
# and Athena is where the apply runs (ansible/playbooks/ubuntu/tailscale-apply).
# Run again to replace it (after generating a new secret for the client and revoking the old one).
set -euo pipefail
cd "$(dirname "$0")/.."
REL=network/tailscale/apply-secrets.sops.yaml
ID=${TAILSCALE_CLIENT_ID:-kdVu9dvg9721CNTRL}
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
printf 'Secret of OAuth client homelab-policy (%s): ' "$ID" >&2; read -rs SEC; echo >&2
[[ $SEC == tskey-client-"$ID"-* ]] || { unset SEC; echo "that secret does not belong to client $ID (a secret starts with tskey-client-<ID>-). Nothing was written."; exit 1; }
printf 'tailscale_policy_client_id: "%s"\ntailscale_policy_client_secret: "%s"\n' "$ID" "$SEC" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset SEC
mv "$REL.new" "$REL"
echo "wrote $REL (encrypted): commit it"
