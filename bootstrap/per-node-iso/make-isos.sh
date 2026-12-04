#!/usr/bin/env bash
# Build per-node Proxmox auto-install ISOs: the node's answer file baked into its own ISO, so the
# install needs no answer server. Used for reinstalling pve-srv-1 (the host that normally runs the
# answer server). Write the ISO directly to a USB stick with dd, not via Ventoy (README.md).
#
# Run on a Proxmox host (amd64): proxmox-auto-install-assistant is amd64-only.
#
# Usage: make-isos.sh <proxmox-ve.iso> [answers-dir] [out-dir]
#        ONLY=pve-srv-1 make-isos.sh <proxmox-ve.iso>      # just one node
set -euo pipefail

ISO="${1:?usage: make-isos.sh <proxmox-ve.iso> [answers-dir] [out-dir]}"
ANSWERS="${2:-$(dirname "${BASH_SOURCE[0]}")/../answers}"
OUT="${3:-./out}"
ONLY="${ONLY:-pve-srv-*}"
# Decrypts answers/root-password-hash.age. pve-srv-1 has this key; on another host, point it at
# any key listed in answers/recipients.txt.
AGE_KEY_FILE="${AGE_KEY_FILE:-/root/.config/age/bootstrap.key}"

command -v proxmox-auto-install-assistant >/dev/null || {
  echo "proxmox-auto-install-assistant not found — run this on a Proxmox node." >&2
  exit 1
}

command -v age >/dev/null || { echo "age not found: apt install age" >&2; exit 1; }
hash="$(age -d -i "$AGE_KEY_FILE" "$ANSWERS/root-password-hash.age")"
[[ "$hash" == '$6$'* || "$hash" == '$y$'* ]] || { echo "root-password-hash.age isn't a crypt hash" >&2; exit 1; }
# The filled-in answer file holds the hash: keep it root-only and delete it afterwards.
umask 077
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT

mkdir -p "$OUT"
shopt -s nullglob
built=0
# shellcheck disable=SC2231  # $ONLY is a glob on purpose
for toml in "$ANSWERS"/$ONLY.toml; do
  node="$(basename "$toml" .toml)"
  echo ">> $node"
  filled="$tmp/$node.toml"
  # | as the sed separator: crypt hashes contain / but never |
  sed "s|@ROOT_PASSWORD_HASH@|$hash|" "$toml" > "$filled"
  proxmox-auto-install-assistant validate-answer "$filled"
  proxmox-auto-install-assistant prepare-iso "$ISO" \
    --fetch-from iso \
    --answer-file "$filled" \
    --output "$OUT/${node}-auto.iso"
  built=$((built + 1))
done
[[ $built -gt 0 ]] || { echo "No answer files matched $ANSWERS/$ONLY.toml" >&2; exit 1; }
echo "Done: $built ISO(s) in $OUT (they contain the root hash: delete them after use)."
echo "Write one to a USB stick with dd (bootstrap/per-node-iso/README.md)."
