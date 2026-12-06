#!/usr/bin/env bash
# Proxmox API token for OpenTofu on pve-srv-1, one per workspace, written straight into SOPS.
#
#   scripts/pve-tofu-token.sh [WORKSPACE]            # look only: what exists on pve-srv-1
#   scripts/pve-tofu-token.sh --apply [WORKSPACE]    # create role, user and token, write the file
#   scripts/pve-tofu-token.sh --rotate [WORKSPACE]   # delete and recreate the token, rewrite the file
#
# WORKSPACE: pbs (default, terraform/pbs) or vms (terraform/vms). The token is named after it
# (tofu@pve!pbs, tofu@pve!vms) and goes to terraform/<WORKSPACE>/proxmox.sops.yaml.
#
# On pve-srv-1: role "Tofu" (create, clone, configure and power VMs, cloud-init, use storage and the
# bridge; no user, permission or host management), user tofu@pve (PVE realm, no system account), one
# token per workspace without privilege separation (it has exactly the user's role), ACL on /.
# The secret goes from Proxmox into terraform/pbs/proxmox.sops.yaml without being printed or
# written to disk in plaintext. Then commit that file. The mini-PC cluster has its own token
# (terraform@pve!tf, terraform/talos); this one is only for pve-srv-1.
#
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
MODE=look
case ${1:-} in --apply|--rotate) MODE=$1; shift ;; esac
WS=${1:-pbs}
case $WS in
  pbs|vms) ;;
  *) echo "usage: $0 [--apply|--rotate] [pbs|vms]"; exit 1 ;;
esac
REL=terraform/$WS/proxmox.sops.yaml
HOST=root@10.10.10.1
ROLE=Tofu
PVEUSER=tofu@pve
TOKEN=$WS
TID="$PVEUSER!$TOKEN"
# VM.Clone and VM.Config.Cloudinit: terraform/vms clones the cloud-init template and sets cloud-init.
PRIVS="VM.Allocate VM.Audit VM.Clone VM.Config.CDROM VM.Config.Cloudinit VM.Config.CPU VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options VM.PowerMgmt Datastore.AllocateSpace Datastore.Audit SDN.Use Sys.Audit"
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
pve() { ssh -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$HOST" "$@"; }
pve true 2>/dev/null || { echo "cannot log in to $HOST with $KEY"; exit 1; }

has_role()  { pve "pveum role list --output-format json" | grep -q "\"roleid\":\"$ROLE\""; }
has_user()  { pve "pveum user list --output-format json" | grep -q "\"userid\":\"$PVEUSER\""; }
has_token() { pve "pveum user token list $PVEUSER --output-format json" 2>/dev/null | grep -q "\"tokenid\":\"$TOKEN\""; }
yn() { if "$@"; then echo yes; else echo no; fi; }

echo "pve-srv-1: role $ROLE: $(yn has_role), user $PVEUSER: $(yn has_user), token $TID: $(yn has_token)"
if [[ -s $REPO/$REL ]]; then echo "$REL: present"; else echo "$REL: missing"; fi
if [[ $MODE == look ]]; then echo "nothing changed. --apply $WS creates what is missing, --rotate $WS replaces the token"; exit 0; fi

command -v sops >/dev/null || { echo "sops not found"; exit 1; }
if has_role; then pve "pveum role modify $ROLE --privs '$PRIVS'"; else pve "pveum role add $ROLE --privs '$PRIVS'"; fi
has_user || pve "pveum user add $PVEUSER --comment 'OpenTofu (terraform/pbs, terraform/vms)'"
pve "pveum acl modify / --users $PVEUSER --roles $ROLE"
if has_token; then
  if [[ $MODE == --rotate ]]; then pve "pveum user token remove $PVEUSER $TOKEN"
  elif [[ -s $REPO/$REL ]]; then echo "token and file exist already: nothing to do (--rotate replaces the token)"; exit 0
  else echo "the token exists but $REL does not, and Proxmox shows a secret only once: run with --rotate"; exit 1; fi
fi
SECRET=$(pve "pveum user token add $PVEUSER $TOKEN --privsep 0 --output-format json" | grep -oE '"value"\s*:\s*"[^"]+"' | sed -E 's/.*"([^"]+)"$/\1/')
[[ ${#SECRET} -ge 30 ]] || { echo "token creation failed (no value returned)"; exit 1; }
cd "$REPO"
printf 'api_token: "%s=%s"\n' "$TID" "$SECRET" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset SECRET
mv "$REL.new" "$REL"
echo "done: $TID (role $ROLE) created and stored in $REL - commit it"
