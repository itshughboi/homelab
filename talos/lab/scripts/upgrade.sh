#!/usr/bin/env bash
# Rolling Talos upgrade to $INSTALLER (env.sh), one node at a time.
# Usage: upgrade.sh [name ...]   (default: all, control planes first)
# Each node: skip if already on the image -> upgrade (drains, reboots, waits)
# -> wait for cluster health before touching the next node.
set -euo pipefail
source "$(dirname "$0")/../env.sh"

want=" $* "
while read -r name _ ip _ _; do
  [[ $# -gt 0 && "$want" != *" $name "* ]] && continue
  # The running schematic ID is the version of the virtual "schematic" extension
  current=$(talosctl -n "$ip" get extensions -o json </dev/null 2>/dev/null |
    jq -r 'select(.spec.metadata.name=="schematic") | .spec.metadata.version' || true)
  running=$(talosctl -n "$ip" version --short </dev/null 2>/dev/null | awk '/Tag:/{t=$2} END{print t}')
  if [[ "$current" == "$SCHEMATIC" && "$running" == "$TALOS_VERSION" ]]; then
    echo ">>> $name: already on $TALOS_VERSION / ${SCHEMATIC:0:12} - skipping"
    continue
  fi
  echo ">>> $name ($ip): ${running:-?} / ${current:0:12} -> $TALOS_VERSION / ${SCHEMATIC:0:12}"
  talosctl -n "$ip" upgrade --image "$INSTALLER" --wait --timeout 15m </dev/null
  echo ">>> $name: waiting for cluster health"
  talosctl -n "$(cp_ips | head -1)" health --wait-timeout 10m </dev/null >/dev/null 2>&1
  echo "    healthy"
done < <(nodes | sort -k2,2 -r -s)   # controlplane before worker
