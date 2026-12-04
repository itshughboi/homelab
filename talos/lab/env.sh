# Shared values for the lab scripts. Sourced, not executed.
# shellcheck shell=bash disable=SC2034  # the variables are used by the scripts that source this file
CLUSTER_NAME="talos-minipc"
TALOS_VERSION="v1.14.4"
SCHEMATIC="53513e54bb39202f35694412577a6bc53d484744d35a126e5d42ef34785c0d83"   # proxmox/schematic.yaml
INSTALLER="factory.talos.dev/metal-installer/${SCHEMATIC}:${TALOS_VERSION}"
VIP="10.10.30.50"
ENDPOINT="https://${VIP}:6443"
SUBNET="10.10.30.0/24"
GATEWAY="10.10.30.254"
# Each node lives on its own Proxmox host: the 6th column of nodes.txt (pve_host <name>).
pve_host() { nodes | awk -v n="$1" '$1==n{print "root@"$6}'; }
CILIUM_VERSION="1.20.3"

# Works when sourced from bash (scripts) or zsh (interactive shell)
# shellcheck disable=SC2296  # ${(%):-%x} is zsh syntax: the fallback when sourced from an interactive zsh
LAB_DIR="$(cd "$(dirname "${BASH_SOURCE[0]:-${(%):-%x}}")" && pwd)"
RENDERED="$LAB_DIR/rendered"
export TALOSCONFIG="$RENDERED/talosconfig"   # os:admin: use it to change things
export KUBECONFIG="$RENDERED/kubeconfig"

# Everyday looking around with the read-only credential (role os:reader, runbook 4.10): it can't
# change anything, reboot, take etcd snapshots or read the machine config (which holds the CA keys).
#   talos-ro get members | talos-ro -n 10.10.30.61 dmesg | talos-ro -n 10.10.30.51 etcd status
talos-ro() { talosctl --talosconfig "$RENDERED/talosconfig-reader" "$@"; }

# Prints "name role ip mac vmid" for each node in nodes.txt
nodes() { grep -v -E '^\s*(#|$)' "$LAB_DIR/nodes.txt"; }
cp_ips() { nodes | awk '$2=="controlplane"{print $3}'; }
