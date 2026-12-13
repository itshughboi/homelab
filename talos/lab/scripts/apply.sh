#!/usr/bin/env bash
# Push rendered configs to nodes.  Usage: apply.sh [name ...]   (default: all)
#  - Node already installed (answers on its static IP)  -> normal authenticated apply
#  - Node in maintenance mode (DHCP IP)                 -> --insecure apply to the IP
#    reported by the Proxmox guest agent for that VM's MAC
set -euo pipefail
source "$(dirname "$0")/../env.sh"

maint_ip() { # vmid mac host -> current IPv4 from the qemu guest agent on that node's Proxmox host
  ssh -n -o BatchMode=yes -o IdentitiesOnly=yes -i ~/.ssh/homelab-mac_id_ed25519 "root@$3" "qm guest cmd $1 network-get-interfaces" |
    jq -r --arg mac "$2" '.[] | select(."hardware-address"==$mac) | ."ip-addresses"[]? |
      select(."ip-address-type"=="ipv4") | ."ip-address"' | head -1
}

want=" $* "
while read -r name role ip mac vmid host _; do
  [[ $# -gt 0 && "$want" != *" $name "* ]] && continue
  cfg="$RENDERED/$name.yaml"
  # Through the control-plane endpoints (the host firewall only lets the cluster reach a worker's
  # API directly). A node in maintenance mode isn't reachable this way, so it takes the else branch.
  if talosctl -n "$ip" version --short >/dev/null 2>&1; then
    echo ">>> $name: installed at $ip - applying (mode auto)"
    talosctl -n "$ip" apply-config -f "$cfg" </dev/null
  else
    mip=$(maint_ip "$vmid" "$mac" "$host")
    [[ -n "$mip" ]] || { echo "!!! $name: not reachable at $ip and no guest-agent IP"; exit 1; }
    echo ">>> $name: maintenance mode at $mip - installing as $role -> $ip"
    talosctl apply-config --insecure -n "$mip" -f "$cfg" </dev/null
  fi
done < <(nodes)
