#!/usr/bin/env bash
# Read-only Proxmox Backup Server API token for the Talos Homepage tile, written straight into SOPS.
#
#   apps/kubernetes/talos/pbs-token.sh            # creates homepage@pbs!talos
#   apps/kubernetes/talos/pbs-token.sh --rotate   # deletes and recreates the token
#
# User homepage@pbs (PBS realm, no password, cannot log in to the UI), token "talos", role Audit on /
# for both (a token never has more than its user). Created on PBS over SSH (root key); the secret
# goes from PBS into the SOPS file without being printed or written to disk in plaintext.
# Then commit homepage-env.sops.yaml; Argo CD applies it. Run from your Mac (needs the SOPS age key).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
PBS=root@10.10.10.6
U=homepage@pbs; TOKEN=talos; TID="$U!$TOKEN"
REL=apps/kubernetes/talos/apps/homepage/homepage-env.sops.yaml
F=$REPO/$REL
# The Mac's homelab key, like every other script (root on PBS must have it: ssh-copy-id once).
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
pbs() { ssh -o BatchMode=yes -i "$KEY" "$PBS" "$@"; }
pbs true 2>/dev/null || { echo "cannot log in to $PBS with $KEY (no password prompt here). Once: ssh-copy-id -i $KEY.pub $PBS"; exit 1; }

pbs "proxmox-backup-manager user list --output-format json" | grep -q "\"userid\":\"$U\"" \
  || pbs "proxmox-backup-manager user create $U --comment 'Homepage widget (read-only)'"
if pbs "proxmox-backup-manager user list-tokens $U --output-format json" | grep -q "\"tokenid\":\"$TID\""; then
  if [[ ${1:-} == --rotate ]]; then pbs "proxmox-backup-manager user delete-token $U $TOKEN"
  else echo "$TID already exists; --rotate to replace it"; exit 1; fi
fi
SECRET=$(pbs "proxmox-backup-manager user generate-token $U $TOKEN" | grep -oE '"value"\s*:\s*"[^"]+"' | sed -E 's/.*"([^"]+)"$/\1/')
[ ${#SECRET} -ge 30 ] || { echo "token creation failed (no value returned)"; exit 1; }
pbs "proxmox-backup-manager acl update / Audit --auth-id '$U'"
pbs "proxmox-backup-manager acl update / Audit --auth-id '$TID'"

export TID SECRET
NEW=$(sops -d "$F" | python3 -c '
import base64, os, sys, yaml
d = yaml.safe_load(sys.stdin); d.pop("sops", None)
b = lambda s: base64.b64encode(s.encode()).decode()
d["data"]["HOMEPAGE_VAR_PBS_USERNAME"] = b(os.environ["TID"])
d["data"]["HOMEPAGE_VAR_PBS_PASSWORD"] = b(os.environ["SECRET"])
print(yaml.safe_dump(d, sort_keys=False))')
unset SECRET
cd "$REPO"
printf '%s' "$NEW" | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$F.new"
unset NEW
mv "$F.new" "$F"
echo "done: $TID (Audit) created and stored in $REL - commit it"
