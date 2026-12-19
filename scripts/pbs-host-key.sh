#!/usr/bin/env bash
# PBS encryption keys for the Proxmox hosts' config backups (ansible/playbooks/backup/host-backups),
# written straight into SOPS.
#
#   scripts/pbs-host-key.sh            # look only: does the file exist, which keys does it hold
#   scripts/pbs-host-key.sh --apply    # make the keys and write the file (refuses if it exists)
#
# One key per Proxmox installation, the same split as their PBS logins (proxmox/pbs-storage):
#   pve-srv-1 -> pve-srv-1's backups      minipc -> pve-srv-2, -3, -4 (one cluster, one /etc/pve)
# The hosts encrypt before upload (proxmox-backup-client --crypt-mode encrypt): PBS, and whatever
# PBS syncs to later, only ever holds ciphertext of /etc/pve/priv, the hosts' SSH keys and the rest.
#
# Create-only, never rotated: a backup can only be read with the key it was made with, so a new key
# would make every older backup unreadable. The SOPS file (homelab + Mac keys) IS the recovery copy;
# losing both age keys loses these backups. A paper copy is optional:
#   sops -d --extract '["minipc"]' <file> | base64 -d > k; proxmox-backup-client key paperkey k; rm k
#
# The keys are made by proxmox-backup-client on pve-srv-2 (the Mac has no PBS client) in a
# root-only folder under /run (RAM), printed once into this pipe and deleted; they are never shown
# and never written to the Mac's disk in plaintext. Then commit the file.
#
# Run from the Mac. SSH key: ~/.ssh/homelab-mac_id_ed25519 (override with SSH_KEY=...).
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
REL=ansible/playbooks/backup/host-backups/pbs-keys.sops.yaml
OUT=$REPO/$REL
MAKER=root@10.10.10.2
NAMES=(pve-srv-1 minipc)

MODE=${1:-look}
case $MODE in
  look|--apply) ;;
  *) echo "usage: $0 [--apply]"; exit 1 ;;
esac

KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=10)
[ -f "$KEY" ] && SSH+=(-i "$KEY")

if [ -e "$OUT" ]; then
  echo "$REL exists, with: $(sops -d "$OUT" | sed -n 's/^\([a-z0-9-]*\):.*/\1/p' | tr '\n' ' ')"
  echo "Never remade: a new key could not read the backups made with the old one."
  exit 0
fi
if [ "$MODE" = look ]; then
  echo "$REL does not exist. --apply makes keys for: ${NAMES[*]} (on $MAKER)."
  exit 0
fi

command -v sops >/dev/null || { echo "sops not found"; exit 2; }
# Each line "name: <base64 of the key file>": YAML with nothing to quote.
# shellcheck disable=SC2029  # NAMES expands here on purpose
"${SSH[@]}" "$MAKER" "set -euo pipefail; umask 077; d=\$(mktemp -d -p /run pbs-host-key.XXXXXX); trap 'rm -rf \"\$d\"' EXIT
  for n in ${NAMES[*]}; do proxmox-backup-client key create --kdf none \"\$d/\$n\" >/dev/null 2>&1; printf '%s: %s\n' \"\$n\" \"\$(base64 -w0 \"\$d/\$n\")\"; done" \
  | sops --config "$REPO/.sops.yaml" encrypt --filename-override "$REL" --input-type yaml --output-type yaml /dev/stdin > "$OUT.tmp"
got=$(sops -d --input-type yaml --output-type yaml "$OUT.tmp" | grep -c '^[a-z0-9-]*: [A-Za-z0-9+/=]\{40,\}$' || true)
[ "$got" -eq "${#NAMES[@]}" ] || { rm -f "$OUT.tmp"; echo "expected ${#NAMES[@]} keys, got $got: nothing written"; exit 1; }
mv "$OUT.tmp" "$OUT"
echo "Wrote $REL (${NAMES[*]}). Commit it."
