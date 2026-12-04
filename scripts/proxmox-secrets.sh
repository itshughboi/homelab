#!/usr/bin/env bash
# Puts the three secrets the Proxmox baseline playbooks need into one SOPS file,
# ansible/playbooks/proxmox/baseline-secrets.sops.yaml (homelab + Mac age keys), so the playbooks
# read them from git instead of copying them off pve-srv-1:
#   cloudflare_acme_token       the Cloudflare token in Proxmox's ACME plugin (DNS-01 for the
#                               certificates of the Proxmox hosts and PBS). Its own token, not
#                               the one Traefik or cert-manager use.
#   proxmox_notifications_priv  /etc/pve/priv/notifications.cfg: the Discord webhook's secrets
#   pocket_id_api_key           the Pocket ID API key the SSO playbooks create OIDC clients with
#
#   scripts/proxmox-secrets.sh            read the first two from pve-srv-1 over SSH, the third
#                                         from the Mac keychain (service pocket-id-api) or a
#                                         hidden prompt, and write the encrypted file
# Values pass through memory only: never printed, never written in plain text. Run it again
# after replacing one of them (docs/5-security/rotation.tsv), then commit the file.
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
cd "$(dirname "$0")/.."
REL=ansible/playbooks/proxmox/baseline-secrets.sops.yaml
REF=root@10.10.10.1
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
command -v sops >/dev/null || { echo "sops not found"; exit 1; }
ssh_ref() { ssh -o BatchMode=yes -o ConnectTimeout=8 -i "$KEY" "$REF" "$@"; }
CF=$(ssh_ref cat /etc/pve/priv/acme/plugins.cfg | python3 -c '
import sys, base64, re
m = re.search(r"dns: cloudflare\n(?:[ \t]+[^\n]*\n)*?[ \t]+data[ \t]+(\S+)", sys.stdin.read())
if not m: sys.exit("no cloudflare plugin on pve-srv-1")
raw = m.group(1).replace("-", "+").replace("_", "/"); raw += "=" * (-len(raw) % 4)
for line in base64.b64decode(raw).decode().splitlines():
    k, _, v = line.partition("=")
    if k == "CF_Token": print(v); break
else: sys.exit("the cloudflare plugin has no CF_Token")
')
PRIV=$(ssh_ref cat /etc/pve/priv/notifications.cfg)
grep -q '^webhook: Discord' <<<"$PRIV" || { unset CF PRIV; echo "no Discord target in pve-srv-1's notification secrets"; exit 1; }
PID=${POCKET_ID_API_KEY:-$(security find-generic-password -s pocket-id-api -w 2>/dev/null || true)}
[[ -n $PID ]] || { printf 'Pocket ID API key: ' >&2; read -rs PID; echo >&2; }
[[ -n $CF && -n $PID ]] || { unset CF PRIV PID; echo "a value is empty. Nothing was written."; exit 1; }
jq -n --arg cf "$CF" --arg priv "$PRIV" --arg pid "$PID" \
  '{cloudflare_acme_token: $cf, proxmox_notifications_priv: $priv, pocket_id_api_key: $pid}' \
  | sops --encrypt --input-type json --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset CF PRIV PID
mv "$REL.new" "$REL"
echo "wrote $REL (encrypted): commit it"
