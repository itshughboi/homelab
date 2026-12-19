#!/usr/bin/env bash
# Writes the Le Potato's SD card for ns2 (the secondary DNS) on the Mac: Ubuntu Server for the board,
# then its first-boot settings (cloud-init): the user hughboi with the two admin keys (the same ones
# opentofu/vms gives every VM), no password login, hostname ns2, and the fixed address 10.10.10.9.
#
#   bootstrap/le-potato/prepare-sd.sh <ubuntu-server-image.img.xz> <disk>     e.g. disk4
#
# <disk> is the SD card as `diskutil list` shows it. The script shows what is on it and asks before
# writing: everything on that disk is replaced. Then put the card in the board, plug it into a
# Management port, power it on, and after a few minutes: ssh hughboi@10.10.10.9.
# Next: ansible/playbooks/ubuntu/setup-potato-bind9 (bootstrap/le-potato/README.md).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
img=${1:?usage: $0 <image.img.xz> <disk>} disk=${2:?usage: $0 <image.img.xz> <disk>}
disk=${disk#/dev/}
[[ $disk =~ ^disk[0-9]+$ ]] || { echo "disk is like disk4 (from diskutil list)"; exit 1; }
[[ -f $img ]] || { echo "no file $img"; exit 1; }
diskutil info "$disk" | grep -q 'Internal: *No' || { echo "$disk is an internal disk: refusing"; exit 1; }

# The admin keys, from the one place they are listed (opentofu/vms/variables.tf)
keys=()   # (no mapfile: macOS's bash is 3.2)
while IFS= read -r k; do keys+=("$k"); done < <(grep -oE 'ssh-ed25519 [A-Za-z0-9+/=]+ [^"]+' opentofu/vms/variables.tf)
((${#keys[@]} >= 2)) || { echo "expected the Mac and Athena keys in opentofu/vms/variables.tf"; exit 1; }

diskutil list "$disk"
read -r -p "Replace everything on /dev/$disk with $(basename "$img")? Type yes: " ok
[[ $ok == yes ]] || exit 1

diskutil unmountDisk "/dev/$disk"
case $img in
  *.xz) xz -dc "$img" ;;
  *.img) cat "$img" ;;
  *) echo "expected .img or .img.xz"; exit 1 ;;
esac | sudo dd of="/dev/r$disk" bs=4m
sync
diskutil mountDisk "/dev/$disk" >/dev/null || true
sleep 3

# The boot partition (FAT) holds cloud-init's first-boot files on Ubuntu's preinstalled images
boot=""
for p in $(diskutil list "$disk" | awk '/(DOS_FAT|Windows_FAT|EFI)/ {print $NF}'); do
  m=$(diskutil info "$p" | awk -F': *' '/Mount Point/ {print $2}')
  [[ -n $m && -f $m/user-data ]] && boot=$m
done
[[ -n $boot ]] || { echo "No cloud-init user-data on the card's boot partition: this image doesn't use cloud-init. Do the first login by hand: bootstrap/le-potato/MANUAL.md"; exit 1; }

{
  echo "#cloud-config"
  echo "# Written by bootstrap/le-potato/prepare-sd.sh"
  echo "hostname: ns2"
  echo "fqdn: ns2.hughboi.cc"
  echo "ssh_pwauth: false"
  echo "users:"
  echo "  - name: hughboi"
  echo "    groups: [sudo]"
  echo "    shell: /bin/bash"
  echo "    sudo: ALL=(ALL) NOPASSWD:ALL"
  echo "    lock_passwd: true"
  echo "    ssh_authorized_keys:"
  for k in "${keys[@]}"; do echo "      - $k"; done
  echo "timezone: America/Denver"
} > "$boot/user-data"
cp bootstrap/le-potato/network-config "$boot/network-config"
diskutil eject "/dev/$disk"
echo "Card ready. Boot the board on a Management port, then: ssh hughboi@10.10.10.9"
