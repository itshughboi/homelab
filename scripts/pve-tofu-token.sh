#!/usr/bin/env bash
# Proxmox API token for OpenTofu on pve-srv-1, one per workspace, written straight into SOPS.
#
#   scripts/pve-tofu-token.sh [WORKSPACE]            # look only: what exists on pve-srv-1
#   scripts/pve-tofu-token.sh --apply [WORKSPACE]    # create role, user and token, write the file
#   scripts/pve-tofu-token.sh --rotate [WORKSPACE]   # delete and recreate the token, rewrite the file
#
# WORKSPACE vms-plan: a read-only token for plans and drift checks of opentofu/vms and
# opentofu/bootstrap (tofu@pve!plan, role "TofuPlan": see VMs, storage and the host, change nothing),
# written to opentofu/vms/proxmox-plan.sops.yaml. scripts/tofu.sh uses it for everything but apply.
#
# WORKSPACE talos-plan: the same read-only token for the mini-PC cluster (pve-srv-2/3/4), for the
# hourly drift plan of opentofu/talos: terraform@pve!plan (the existing OpenTofu user there), role
# TofuPlan, written to opentofu/talos/proxmox-plan.sops.yaml. Nothing else is changed on the mini PCs
# (no Tofu role, user or storage settings: those belong to pve-srv-1's workspaces).
#
# WORKSPACE: pbs (default, opentofu/pbs) or vms (opentofu/vms). The token is named after it
# (tofu@pve!pbs, tofu@pve!vms) and goes to opentofu/<WORKSPACE>/proxmox.sops.yaml.
#
# On pve-srv-1: role "Tofu" (create, clone, configure and power VMs, cloud-init, use storage and the
# bridge, upload images; no user, permission or host management), and the content type "import" on
# the storage local (for opentofu/vms/template.tf), role "TofuImages" on /storage/local only (replace
# the template's image there: deleting the old file needs Datastore.Allocate), user tofu@pve (PVE realm, no system account), one
# token per workspace without privilege separation (it has exactly the user's role), ACL on /.
# The secret goes from Proxmox into opentofu/pbs/proxmox.sops.yaml without being printed or
# written to disk in plaintext. Then commit that file. The mini-PC cluster has its own token
# (terraform@pve!tf, opentofu/talos); this one is only for pve-srv-1.
#
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
MODE=look
case ${1:-} in --apply|--rotate) MODE=$1; shift ;; esac
WS=${1:-pbs}
case $WS in
  pbs|vms|vms-plan|talos-plan) ;;
  *) echo "usage: $0 [--apply|--rotate] [pbs|vms|vms-plan|talos-plan]"; exit 1 ;;
esac
REL=opentofu/$WS/proxmox.sops.yaml
HOST=root@10.10.10.1
ROLE=Tofu
PVEUSER=tofu@pve
TOKEN=$WS
PRIVSEP=0
if [[ $WS == vms-plan ]]; then
  # Its own role and privilege separation: the token gets only TofuPlan, whatever the user may do.
  REL=opentofu/vms/proxmox-plan.sops.yaml; TOKEN=plan; PLAN_ROLE=TofuPlan; PRIVSEP=1
  # VM.Config.Disk: Proxmox lets a token read a VM's disk volumes (the provider does, for every VM
  # with a disk) only with this, so it is not strictly read-only: it could detach a disk. It cannot
  # create, start, stop or delete anything, and the full token sits on Athena anyway (Semaphore apply).
  PLAN_PRIVS="VM.Audit VM.GuestAgent.Audit VM.Config.Disk Datastore.Audit Sys.Audit"
fi
if [[ $WS == talos-plan ]]; then
  HOST=root@10.10.10.2; PVEUSER=terraform@pve
  REL=opentofu/talos/proxmox-plan.sops.yaml; TOKEN=plan; PLAN_ROLE=TofuPlan; PRIVSEP=1
  PLAN_PRIVS="VM.Audit VM.GuestAgent.Audit VM.Config.Disk Datastore.Audit Sys.Audit"
fi
TID="$PVEUSER!$TOKEN"
# VM.Clone and VM.Config.Cloudinit: opentofu/vms clones the cloud-init template and sets cloud-init.
# Datastore.AllocateTemplate: opentofu/vms uploads the Ubuntu cloud image for the template (template.tf).
# VM.GuestAgent.Audit: the provider reads a VM's addresses from its guest agent (read-only).
PRIVS="VM.Allocate VM.Audit VM.GuestAgent.Audit VM.Clone VM.Config.CDROM VM.Config.Cloudinit VM.Config.CPU VM.Config.Disk VM.Config.HWType VM.Config.Memory VM.Config.Network VM.Config.Options VM.PowerMgmt Datastore.AllocateSpace Datastore.AllocateTemplate Datastore.Audit SDN.Use Sys.Audit"
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
pve() { ssh -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$HOST" "$@"; }
pve true 2>/dev/null || { echo "cannot log in to $HOST with $KEY"; exit 1; }

has_role()  { pve "pveum role list --output-format json" | grep -q "\"roleid\":\"$ROLE\""; }
has_user()  { pve "pveum user list --output-format json" | grep -q "\"userid\":\"$PVEUSER\""; }
has_token() { pve "pveum user token list $PVEUSER --output-format json" 2>/dev/null | grep -q "\"tokenid\":\"$TOKEN\""; }
yn() { if "$@"; then echo yes; else echo no; fi; }

echo "$HOST: role $ROLE: $(yn has_role), user $PVEUSER: $(yn has_user), token $TID: $(yn has_token)"
if [[ -s $REPO/$REL ]]; then echo "$REL: present"; else echo "$REL: missing"; fi
if [[ $MODE == look ]]; then echo "nothing changed. --apply $WS creates what is missing, --rotate $WS replaces the token"; exit 0; fi

command -v sops >/dev/null || { echo "sops not found"; exit 1; }
if [[ $WS == talos-plan ]]; then
  has_user || { echo "$PVEUSER doesn't exist on $HOST: the mini-PC cluster's OpenTofu user should"; exit 1; }
else
if has_role; then pve "pveum role modify $ROLE --privs '$PRIVS'"; else pve "pveum role add $ROLE --privs '$PRIVS'"; fi
has_user || pve "pveum user add $PVEUSER --comment 'OpenTofu (opentofu/pbs, opentofu/vms)'"
pve "pveum acl modify / --users $PVEUSER --roles $ROLE"
if [[ $PRIVSEP == 1 ]]; then
  if pve "pveum role list --output-format json" | grep -q "\"roleid\":\"$PLAN_ROLE\""; then
    pve "pveum role modify $PLAN_ROLE --privs '$PLAN_PRIVS'"
  else
    pve "pveum role add $PLAN_ROLE --privs '$PLAN_PRIVS'"
  fi
fi
# The storage `local` must accept the content type "import" for the template's cloud image
# (opentofu/vms/template.tf); Proxmox leaves it off by default. Added to what it already allows.
content=$(pve "pvesh get /storage/local --output-format json" | grep -oE '"content":"[^"]*"' | cut -d'"' -f4)
case ",$content," in
  *,import,*) ;;
  *) pve "pvesm set local --content '$content,import'"; echo "storage local: content type import added" ;;
esac
# A newer cloud image replaces the old one, and Proxmox lets a token delete a file from a storage
# only with Datastore.Allocate on it (without it the apply destroys the template, then stops at the
# old image: 2026-12-14). Given on /storage/local alone, in its own role: on / it would also allow
# changing or removing every storage. A role on a path replaces the one inherited from /, so this
# one repeats the storage privileges of the role above.
IMG_ROLE=TofuImages
IMG_PRIVS="Datastore.Allocate Datastore.AllocateSpace Datastore.AllocateTemplate Datastore.Audit"
if pve "pveum role list --output-format json" | grep -q "\"roleid\":\"$IMG_ROLE\""; then
  pve "pveum role modify $IMG_ROLE --privs '$IMG_PRIVS'"
else
  pve "pveum role add $IMG_ROLE --privs '$IMG_PRIVS'"
fi
pve "pveum acl modify /storage/local --users $PVEUSER --roles $IMG_ROLE"
fi   # talos-plan: none of the pve-srv-1 roles, users or storage settings
if [[ $PRIVSEP == 1 ]] && [[ $WS == talos-plan ]]; then
  if pve "pveum role list --output-format json" | grep -q "\"roleid\":\"$PLAN_ROLE\""; then
    pve "pveum role modify $PLAN_ROLE --privs '$PLAN_PRIVS'"
  else
    pve "pveum role add $PLAN_ROLE --privs '$PLAN_PRIVS'"
  fi
fi
if has_token; then
  if [[ $MODE == --rotate ]]; then pve "pveum user token remove $PVEUSER $TOKEN"
  elif [[ -s $REPO/$REL ]]; then echo "token and file exist already: nothing to do (--rotate replaces the token)"; exit 0
  else echo "the token exists but $REL does not, and Proxmox shows a secret only once: run with --rotate"; exit 1; fi
fi
SECRET=$(pve "pveum user token add $PVEUSER $TOKEN --privsep $PRIVSEP --output-format json" | grep -oE '"value"\s*:\s*"[^"]+"' | sed -E 's/.*"([^"]+)"$/\1/')
[[ ${#SECRET} -ge 30 ]] || { echo "token creation failed (no value returned)"; exit 1; }
[[ $PRIVSEP == 1 ]] && pve "pveum acl modify / --tokens '$TID' --roles $PLAN_ROLE"
cd "$REPO"
printf 'api_token: "%s=%s"\n' "$TID" "$SECRET" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REPO/$REL" /dev/stdin > "$REL.new"
unset SECRET
mv "$REL.new" "$REL"
echo "done: $TID (role ${PLAN_ROLE:-$ROLE}) created and stored in $REL - commit it"
