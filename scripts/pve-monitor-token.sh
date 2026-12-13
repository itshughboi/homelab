#!/usr/bin/env bash
# Read-only Proxmox API tokens for the Proxmox exporter (apps/docker/monitoring, on the monitor VM),
# written straight into SOPS.
#
#   scripts/pve-monitor-token.sh            # look only: what exists on each cluster
#   scripts/pve-monitor-token.sh --apply    # create the user and token on both, write the file
#   scripts/pve-monitor-token.sh --rotate   # delete and recreate both tokens, rewrite the file
#
# There are two separate Proxmox installations, so there are two tokens:
#   module "default" -> pve-srv-1                      (root@10.10.10.1)
#   module "minipc"  -> the mini-PC cluster pve-srv-2/3/4 (root@10.10.10.4, any member answers
#                       for the whole cluster; pve-srv-4 is the one that stays up)
# On each: user prometheus@pve (PVE realm, no system account), token "dock-prod" (named after the
# host the exporter first ran on; renaming it means recreating it) with privilege separation,
# role PVEAuditor on / (read-only). The secrets go from Proxmox into
# apps/docker/monitoring/pve-exporter/pve.yaml.sops without being printed or written to disk in
# plaintext. The file is always written whole (both modules), so nothing has to be decrypted and
# the Mac only needs the public key in .sops.yaml. Then commit the file; sops-deploy decrypts it
# to pve.yaml on the monitor VM.
#
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
REL=apps/docker/monitoring/pve-exporter/pve.yaml.sops
PVEUSER=prometheus@pve
TOKEN=dock-prod
TID="$PVEUSER!$TOKEN"
CLUSTERS=("default=root@10.10.10.1" "minipc=root@10.10.10.4")

MODE=${1:-look}
case $MODE in
  look|--apply|--rotate) ;;
  *) echo "usage: $0 [--apply|--rotate]"; exit 1 ;;
esac

KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)
[ -f "$KEY" ] && SSH+=(-i "$KEY")

has_user()  { "${SSH[@]}" "$1" "pveum user list --output-format json" | grep -q "\"userid\":\"$PVEUSER\""; }
has_token() { "${SSH[@]}" "$1" "pveum user token list $PVEUSER --output-format json" 2>/dev/null | grep -q "\"tokenid\":\"$TOKEN\""; }

# 1. Look at both clusters before changing either, so a problem on the second one cannot leave
#    a fresh token on the first with its secret lost.
blocked=0
for c in "${CLUSTERS[@]}"; do
  mod=${c%%=*}; host=${c#*=}
  "${SSH[@]}" "$host" true || { echo "$mod: cannot reach $host over SSH"; exit 1; }
  if has_user "$host"; then u=exists; else u=missing; fi
  if [ $u = exists ] && has_token "$host"; then t=exists; else t=missing; fi
  echo "$mod ($host): user $PVEUSER $u, token $TOKEN $t"
  if [ $t = exists ] && [ "$MODE" = --apply ]; then blocked=1; fi
done
if [ "$MODE" = look ]; then echo "nothing changed. --apply creates what is missing; --rotate replaces the tokens"; exit 0; fi
if [ $blocked = 1 ]; then echo "a token already exists and its secret cannot be read back: use --rotate to replace both"; exit 1; fi
command -v sops >/dev/null || { echo "sops not found"; exit 1; }

# 2. Create, and collect the config in memory.
YAML=""
for c in "${CLUSTERS[@]}"; do
  mod=${c%%=*}; host=${c#*=}
  has_user "$host" || "${SSH[@]}" "$host" "pveum user add $PVEUSER --comment 'Prometheus exporter (read-only)'"
  # with privilege separation a token can never have more than its user: the user needs the role too
  "${SSH[@]}" "$host" "pveum acl modify / --users '$PVEUSER' --roles PVEAuditor"
  if has_token "$host"; then "${SSH[@]}" "$host" "pveum user token remove $PVEUSER $TOKEN"; fi
  SECRET=$("${SSH[@]}" "$host" "pveum user token add $PVEUSER $TOKEN --privsep 1 --comment 'pve-exporter in apps/docker/monitoring (read-only, PVEAuditor)' --output-format json" \
    | python3 -c 'import json,sys; print(json.load(sys.stdin)["value"])')
  [ ${#SECRET} -ge 30 ] || { echo "$mod: token creation failed"; exit 1; }
  "${SSH[@]}" "$host" "pveum acl modify / --tokens '$TID' --roles PVEAuditor"
  # Prove the token works before it goes into git (header from stdin: not visible in ps).
  if printf 'Authorization: PVEAPIToken=%s=%s\n' "$TID" "$SECRET" \
      | curl -ksf -m 10 -H @- "https://${host#*@}:8006/api2/json/cluster/resources" >/dev/null; then
    echo "$mod: $TID created, API answers with it"
  else
    echo "$mod: $TID created, but the API test from this machine failed (check after deploy)"
  fi
  YAML+="$mod:"$'\n'"  user: $PVEUSER"$'\n'"  token_name: $TOKEN"$'\n'"  token_value: $SECRET"$'\n'"  verify_ssl: false"$'\n'
  unset SECRET
done

# 3. Encrypt. "<name>.sops" is sops' binary format (a JSON wrapper), which is what sops-deploy
#    expects for config files.
cd "$REPO"
mkdir -p "$(dirname "$REL")"
printf '%s' "$YAML" | sops --encrypt --input-type binary --output-type binary --filename-override "$REL" /dev/stdin > "$REL.new"
unset YAML
mv "$REL.new" "$REL"
echo "done: wrote $REL - commit it"
