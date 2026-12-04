#!/usr/bin/env bash
# Read-only Proxmox API tokens for the Talos cluster, written straight into SOPS.
#
#   apps/kubernetes/talos/pve-token.sh homepage       # api@pam!homepage-talos     -> homepage widget
#   apps/kubernetes/talos/pve-token.sh homepage-minipc  # homepage@pve!talos on the mini-PC cluster
#                                                       # (pve-srv-2/3/4) -> homepage widgets for those hosts
#   add --rotate to delete and recreate an existing token
#
# Each token: user api@pam, privilege separation on, role PVEAuditor on / (read-only), one per
# consumer so each can be revoked alone. Created on pve-srv-1 over SSH (root key); homepage-minipc
# goes to the mini-PC cluster instead (a separate Proxmox installation, so pve-srv-1's token doesn't
# work there) and uses a PVE-realm user, homepage@pve, created if missing. The secret goes
# from Proxmox into the SOPS file without being printed or written to disk in plaintext.
# Then commit the .sops.yaml file; Argo CD applies it. Run from your Mac (needs the SOPS age key).
# The Proxmox exporter's tokens are not made here any more: it runs on dock-prod since 2026-11-27
# (scripts/pve-monitor-token.sh).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
PVE=root@10.10.10.1
PVEUSER=api@pam

case ${1:-} in
  homepage)     TOKEN=homepage-talos;     REL=apps/kubernetes/talos/apps/homepage/homepage-env.sops.yaml ;;
  homepage-minipc)
    # Any member answers for the whole cluster; pve-srv-4 is the one that stays up.
    PVE=root@10.10.10.4; PVEUSER=homepage@pve; TOKEN=talos
    REL=apps/kubernetes/talos/apps/homepage/homepage-env.sops.yaml ;;
  *) echo "usage: $0 homepage|homepage-minipc [--rotate]"; exit 1 ;;
esac
TID="$PVEUSER!$TOKEN"
F=$REPO/$REL

if [[ $PVEUSER == *@pve ]]; then   # PVE-realm user (no system account needed): create once, read-only
  ssh -o BatchMode=yes $PVE "pveum user list --output-format json" | grep -q "\"userid\":\"$PVEUSER\"" \
    || ssh -o BatchMode=yes $PVE "pveum user add $PVEUSER --comment 'Homepage widgets (read-only)'"
  # with privilege separation a token can never have more than its user: the user needs the role too
  ssh -o BatchMode=yes $PVE "pveum acl modify / --users '$PVEUSER' --roles PVEAuditor"
fi
if ssh -o BatchMode=yes $PVE "pveum user token list $PVEUSER --output-format json" | grep -q "\"tokenid\":\"$TOKEN\""; then
  if [[ ${2:-} == --rotate ]]; then
    ssh -o BatchMode=yes $PVE "pveum user token remove $PVEUSER $TOKEN"
  else
    echo "$TID already exists; --rotate to replace it"; exit 1
  fi
fi
SECRET=$(ssh -o BatchMode=yes $PVE "pveum user token add $PVEUSER $TOKEN --privsep 1 --comment 'Talos $1 (read-only, PVEAuditor)' --output-format json" \
  | python3 -c 'import json,sys; print(json.load(sys.stdin)["value"])')
[ ${#SECRET} -ge 30 ] || { echo "token creation failed"; exit 1; }
ssh -o BatchMode=yes $PVE "pveum acl modify / --tokens '$TID' --roles PVEAuditor"

export TID TOKEN SECRET KIND=$1
NEW=$(sops -d "$F" | python3 -c '
import base64, os, sys, yaml
d = yaml.safe_load(sys.stdin); d.pop("sops", None)
b = lambda s: base64.b64encode(s.encode()).decode()
var = "PROXMOX_MINIPC" if os.environ["KIND"] == "homepage-minipc" else "PROXMOX"
d["data"]["HOMEPAGE_VAR_%s_USERNAME" % var] = b(os.environ["TID"])
d["data"]["HOMEPAGE_VAR_%s_PASSWORD" % var] = b(os.environ["SECRET"])
print(yaml.safe_dump(d, sort_keys=False))')
unset SECRET
cd "$REPO"
printf '%s' "$NEW" | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$F.new"
unset NEW
mv "$F.new" "$F"
echo "done: $TID (PVEAuditor) created and stored in $REL - commit it"
