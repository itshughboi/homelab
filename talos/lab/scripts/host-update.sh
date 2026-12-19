#!/usr/bin/env bash
# host-update.sh [--plan] [pve-srv-N ...]: patch the mini-PC Proxmox hosts under the Talos cluster,
# one host at a time, with the cluster kept healthy between them (Audit-2026-12-09 P-16; replaces
# ansible/playbooks/proxmox/cluster-update, which tried to live-migrate VMs that can't move).
# Default order: pve-srv-4, pve-srv-3, pve-srv-2. pve-srv-1 is never touched here (standalone, it
# runs every other VM: its own window, ansible/playbooks/proxmox/repos with pve_allow_srv1_reboot).
#
#   talos/lab/scripts/host-update.sh --plan      what each host would get, changes nothing
#   talos/lab/scripts/host-update.sh             do it
#   talos/lab/scripts/host-update.sh pve-srv-3   one host
#
# For each host:
#   1. gate: talosctl health, every node Ready, every attached Longhorn volume healthy; else stop
#   2. packages: the proxmox/repos playbook (no-subscription repo, apt full-upgrade), no reboot
#   3. the running kernel is the newest installed: done with this host
#   4. otherwise: shut its Talos nodes down cleanly (talosctl shutdown cordons and drains first,
#      docs/9-talos/12-Operations.md 12.3), wait for the VMs to stop, reboot the host (the same
#      playbook, pve_reboot=true), wait for the VMs to start again (on_boot) and their nodes to be
#      Ready, uncordon them, then the gate again before the next host
# Stops at the first problem and says where; ntfy topic homelab-provisioning hears start, end, failure.
# Run from the checkout with talos/lab/rendered (talosconfig, kubeconfig): the Mac. Needs talosctl,
# kubectl, jq, ansible-playbook, and SSH as root to the hosts.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
REPO=$(cd "$(dirname "$0")/../../.." && pwd)
NTFY=https://ntfy.hughboi.cc/homelab-provisioning
LONGHORN_WAIT=${LONGHORN_WAIT:-1800}
# No associative arrays or mapfile: the Mac's /bin/bash is 3.2.
host_ip() { case $1 in pve-srv-2) echo 10.10.10.2 ;; pve-srv-3) echo 10.10.10.3 ;; pve-srv-4) echo 10.10.10.4 ;; *) return 1 ;; esac; }

PLAN=false
if [[ ${1:-} == --plan ]]; then PLAN=true; shift; fi
HOSTS=("$@"); ((${#HOSTS[@]})) || HOSTS=(pve-srv-4 pve-srv-3 pve-srv-2)
for h in "${HOSTS[@]}"; do host_ip "$h" >/dev/null || { echo "unknown or excluded host: $h (only pve-srv-2, 3, 4)"; exit 2; }; done

# ntfy token of sender "mac" (apps/docker/ntfy/senders.tsv), read once from SOPS
NTFY_TOKEN=$(sops -d --extract '["senders"]["mac"]["token"]' "$REPO/ansible/ntfy-senders.sops.yaml" 2>/dev/null || true)
note() { printf 'Authorization: Bearer %s\n' "$NTFY_TOKEN" | curl -sf -m 10 -H @- -H "Title: $1" -H "Tags: ${3:-arrows_counterclockwise}" -d "$2" "$NTFY" >/dev/null || true; }
current=""
on_exit() {
  local rc=$?
  if ((rc != 0)) && ! $PLAN; then
    note "Host update stopped: ${current:-before the first host}" "talos/lab/scripts/host-update.sh stopped (exit $rc). Fix it, then run it again for the hosts left." rotating_light
  fi
}
trap on_exit EXIT

# The Talos nodes on a host: nodes.txt names the host by its name or its address (column 6).
nodes_on() { nodes | awk -v n="$1" -v ip="$(host_ip "$1")" '$6==n || $6==ip {print $1, $2, $3, $5}'; }
kernel_state() {  # "running newest" on the host
  ssh -o BatchMode=yes -o ConnectTimeout=10 "root@$(host_ip "$1")" 'echo "$(uname -r) $(ls -1v /boot/vmlinuz-* | tail -n1 | sed "s|/boot/vmlinuz-||")"'
}
longhorn_unhealthy() {
  kubectl -n longhorn-system get volumes.longhorn.io -o json 2>/dev/null |
    jq '[.items[] | select(.status.state == "attached" and .status.robustness != "healthy")] | length' 2>/dev/null || echo -1
}
gate() {
  echo "    gate: cluster health"
  talosctl -n "$(cp_ips | head -1)" health --wait-timeout 10m </dev/null >/dev/null 2>&1 || { echo "!!! talosctl health failed"; return 1; }
  local notready; notready=$(kubectl get nodes -o json | jq -r '.items[] | select(any(.status.conditions[]; .type=="Ready" and .status!="True")) | .metadata.name')
  [[ -z $notready ]] || { echo "!!! not Ready: $notready"; return 1; }
  local waited=0 n
  while :; do
    n=$(longhorn_unhealthy)
    [[ $n == 0 ]] && { echo "    gate: passed (nodes Ready, Longhorn healthy)"; return 0; }
    ((waited >= LONGHORN_WAIT)) && { echo "!!! Longhorn not healthy after ${LONGHORN_WAIT}s ($([[ $n == -1 ]] && echo 'no answer' || echo "$n volume(s)"))"; return 1; }
    ((waited % 60 == 0)) && echo "    gate: Longhorn $([[ $n == -1 ]] && echo 'not answering' || echo "has $n volume(s) rebuilding"), waiting"
    sleep 15; waited=$((waited + 15))
  done
}
LOG=$(mktemp -t host-update.XXXXXX)
playbook() {  # the proxmox/repos playbook on one host; its output only when it fails
  if ! (cd "$REPO/ansible" && ansible-playbook playbooks/proxmox/repos/main.yaml -l "$1" "${@:2}") >"$LOG" 2>&1; then
    tail -n 40 "$LOG"; echo "!!! proxmox/repos failed on $1 (full output: $LOG)"; return 1
  fi
}
missing=""; for t in talosctl kubectl jq ansible-playbook ssh curl; do command -v "$t" >/dev/null || missing+=" $t"; done
[[ -z $missing ]] || { echo "missing on this machine:$missing"; exit 2; }
[[ -f $TALOSCONFIG && -f $KUBECONFIG ]] || { echo "no talosconfig/kubeconfig in talos/lab/rendered (run it from the Mac checkout)"; exit 2; }

$PLAN || note "Host update: starting" "Hosts, in order: ${HOSTS[*]}"
for h in "${HOSTS[@]}"; do
  current=$h; ip=$(host_ip "$h")
  on=(); while IFS= read -r line; do on+=("$line"); done < <(nodes_on "$h")
  echo ">>> $h ($ip): Talos nodes $(for l in ${on[@]+"${on[@]}"}; do printf '%s ' "${l%% *}"; done)"
  if $PLAN; then
    ssh -o BatchMode=yes "root@$ip" 'apt-get -qq update >/dev/null 2>&1; echo "    $(apt-get -s dist-upgrade | grep -c "^Inst") packages to upgrade"; apt-get -s dist-upgrade | grep -E "^Inst (proxmox-kernel|pve-kernel)" | sed "s/^/    kernel: /" || true'
    read -r run newest < <(kernel_state "$h"); echo "    kernel running $run, newest installed $newest"
    continue
  fi
  gate
  echo "    packages (proxmox/repos, no reboot)"
  playbook "$h" -e pve_reboot=false
  read -r run newest < <(kernel_state "$h")
  if [[ $run == "$newest" ]]; then echo "    kernel $run is the newest: no reboot"; continue; fi
  echo "    new kernel $newest (running $run): reboot"
  for line in ${on[@]+"${on[@]}"}; do read -r name _ nip _ <<<"$line"
    echo "    shut down $name (cordon, drain, power off)"
    talosctl -n "$nip" shutdown --wait=false </dev/null >/dev/null
  done
  for line in ${on[@]+"${on[@]}"}; do read -r name _ _ vmid <<<"$line"
    waited=0
    until ssh -o BatchMode=yes "root@$ip" "qm status $vmid" | grep -q stopped; do
      ((waited >= 900)) && { echo "!!! VM $vmid ($name) still running after 15 min"; exit 1; }
      sleep 10; waited=$((waited + 10))
    done
    echo "    $name stopped"
  done
  playbook "$h" -e pve_upgrade=false -e pve_reboot=true
  read -r run newest < <(kernel_state "$h"); echo "    back on $run"
  for line in ${on[@]+"${on[@]}"}; do read -r name _ _ _ <<<"$line"
    kubectl wait --for=condition=Ready "node/$name" --timeout=20m >/dev/null
    kubectl uncordon "$name" >/dev/null
    echo "    $name Ready, uncordoned"
  done
  gate
  echo "    $h done"
done
$PLAN || note "Host update: done" "Patched: ${HOSTS[*]}" white_check_mark
current=""
