#!/usr/bin/env bash
# talos-lab.sh - create THIS host's share of the 6-node mini-PC Talos cluster (VLAN 30).
# Run on each mini PC (pve-srv-2 and pve-srv-3); each creates only the VMs whose host column is
# its own management IP. Re-runnable. TEST build with the scripts (2026-10-25); to be rebuilt with
# Terraform.
#   for h in 10.10.10.2 10.10.10.3; do
#     scp talos/proxmox/talos-lab.sh talos/proxmox/schematic.yaml root@$h:/root/
#     ssh root@$h bash /root/talos-lab.sh
#   done
set -euo pipefail

# ── Values ──────────────────────────────────────────────────────────────
TALOS_VERSION="v1.14.4"     # must match talosctl on the Mac and lab/env.sh
STORAGE="local-lvm"         # VM disk storage
BRIDGE="vmbr0"              # the VLAN-aware bridge on the mini PCs
VLAN_TAG="30"               # VLAN 30: Talos (used to be k3s)
ISO_DIR="/var/lib/vz/template/iso"
SCHEMATIC_FILE="$(dirname "$0")/schematic.yaml"

# id  name          RAM(MB) cores MAC              data-disk(GB)  host (must match lab/nodes.txt)
NODES="
901 talos-mini-cp1 4096  2 BC:24:11:00:09:01 0    10.10.10.2
902 talos-mini-cp2 4096  2 BC:24:11:00:09:02 0    10.10.10.3
903 talos-mini-cp3 4096  2 BC:24:11:00:09:03 0    10.10.10.2
904 talos-mini-w1  10240 4 BC:24:11:00:09:04 100  10.10.10.2
905 talos-mini-w2  10240 4 BC:24:11:00:09:05 100  10.10.10.3
906 talos-mini-w3  10240 4 BC:24:11:00:09:06 100  10.10.10.3
"
MY_IP=$(ip -4 -o addr show dev vmbr0 | awk '{print $4}' | cut -d/ -f1 | head -1)
echo "This host: $(hostname) ($MY_IP)"

# ── 1. Prereqs ──────────────────────────────────────────────────────────
if ! command -v jq >/dev/null || ! command -v curl >/dev/null; then
  apt-get update -qq && apt-get install -y -qq jq curl
fi

# ── 2. Check the Talos version exists at the Image Factory ──────────────
if ! curl -fsS https://factory.talos.dev/versions | jq -r '.[]' | grep -qx "$TALOS_VERSION"; then
  echo "ERROR: $TALOS_VERSION not found at factory.talos.dev. Latest versions:"
  curl -fsS https://factory.talos.dev/versions | jq -r '.[]' | tail -5
  exit 1
fi

# ── 3. Image Factory schematic (extensions baked into the image) ────────
SCHEMATIC=$(curl -fsS -X POST --data-binary @"$SCHEMATIC_FILE" \
  https://factory.talos.dev/schematics | jq -r .id)
[[ -n "$SCHEMATIC" && "$SCHEMATIC" != "null" ]] || { echo "ERROR: no schematic ID"; exit 1; }
echo "Schematic ID:    $SCHEMATIC"
echo "Installer image: factory.talos.dev/metal-installer/${SCHEMATIC}:${TALOS_VERSION}"
echo "  ^ must match UnattendedInstallConfig.installer.image in lab/patches/common.yaml"
# Schematic in the name: a changed extension list must never reuse an old ISO
ISO_NAME="talos-${TALOS_VERSION}-${SCHEMATIC:0:8}.iso"

# ── 4. Download the ISO (skip if already there) ─────────────────────────
if [[ ! -s "$ISO_DIR/$ISO_NAME" ]]; then
  wget -q --show-progress -O "$ISO_DIR/$ISO_NAME.part" \
    "https://factory.talos.dev/image/${SCHEMATIC}/${TALOS_VERSION}/metal-amd64.iso"
  mv "$ISO_DIR/$ISO_NAME.part" "$ISO_DIR/$ISO_NAME"
fi
ls -lh "$ISO_DIR/$ISO_NAME"

# ── 5. Create + start the VMs (skip any that already exist) ─────────────
NET_OPTS="bridge=${BRIDGE}${VLAN_TAG:+,tag=${VLAN_TAG}}"

while read -r id name mem cores mac data host; do
  [[ -z "$id" ]] && continue
  [[ "$host" == "$MY_IP" ]] || continue   # a VM for the other mini PC
  if qm status "$id" &>/dev/null; then
    # Existing VM: only add the data disk if it's missing (hot-plugged, no reboot)
    if [[ "${data:-0}" -gt 0 ]] && ! qm config "$id" | grep -q '^scsi1:'; then
      echo ">>> $id: adding ${data}G data disk"
      qm set "$id" --scsi1 "${STORAGE}:${data},discard=on,ssd=1,iothread=1"
    else
      echo "VM $id already exists - skipping"
    fi
    continue
  fi
  DATA_DISK=()
  [[ "${data:-0}" -gt 0 ]] && DATA_DISK=(--scsi1 "${STORAGE}:${data},discard=on,ssd=1,iothread=1")
  echo ">>> Creating $id $name"
  qm create "$id" --name "$name" --tags talos-minipc \
    --memory "$mem" --balloon 0 --cores "$cores" --cpu host \
    --machine q35 --bios ovmf --ostype l26 --agent enabled=1 --onboot 1 \
    --efidisk0 "${STORAGE}:1,efitype=4m,pre-enrolled-keys=0" \
    --scsihw virtio-scsi-single \
    --scsi0 "${STORAGE}:32,discard=on,ssd=1,iothread=1" \
    "${DATA_DISK[@]}" \
    --net0 "virtio=${mac},${NET_OPTS}" \
    --ide2 "local:iso/${ISO_NAME},media=cdrom" \
    --boot "order=scsi0;ide2"
  qm start "$id"
done <<< "$NODES"

echo
echo "Done. Each VM console should show Talos maintenance mode with a DHCP IP."
qm list | grep -E 'talos-mini|VMID'
