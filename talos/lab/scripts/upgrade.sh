#!/usr/bin/env bash
# Rolling Talos upgrade to $INSTALLER (env.sh), one node at a time.
# Usage: upgrade.sh [--plan] [name ...]   (default: all, control planes first)
#   --plan   only list which nodes would be upgraded, from what to what; change nothing
# Each node: skip if already on the image -> upgrade (drains, reboots, waits)
# -> wait for cluster health, and after a worker for every attached Longhorn volume to be
#    healthy again, before touching the next node (Audit-2026-12-09 P-21): a worker's reboot
#    takes one copy of each volume away, and upgrading the next worker before Longhorn has
#    rebuilt it can leave a volume with no healthy copy.
# Needs talosctl, kubectl and jq (KUBECONFIG and TALOSCONFIG come from env.sh).
set -euo pipefail
source "$(dirname "$0")/../env.sh"

PLAN=false
if [[ ${1:-} == --plan ]]; then PLAN=true; shift; fi
LONGHORN_WAIT=${LONGHORN_WAIT:-1800}   # seconds to wait for Longhorn after a worker

# Attached Longhorn volumes that are not healthy (degraded, rebuilding, faulted). -1 = no answer.
longhorn_unhealthy() {
  kubectl -n longhorn-system get volumes.longhorn.io -o json 2>/dev/null |
    jq '[.items[] | select(.status.state == "attached" and .status.robustness != "healthy")] | length' 2>/dev/null || echo -1
}
wait_longhorn() {
  local waited=0 n
  while :; do
    n=$(longhorn_unhealthy)
    [[ $n == 0 ]] && { echo "    Longhorn: every attached volume healthy"; return 0; }
    if ((waited >= LONGHORN_WAIT)); then
      echo "!!! Longhorn not healthy after ${LONGHORN_WAIT}s ($([[ $n == -1 ]] && echo 'no answer from the API' || echo "$n volume(s)")); stopping before the next node"
      return 1
    fi
    ((waited % 60 == 0)) && echo "    Longhorn: $( [[ $n == -1 ]] && echo 'no answer from the API' || echo "$n volume(s) rebuilding or degraded" ), waiting"
    sleep 15; waited=$((waited + 15))
  done
}

if ! $PLAN; then
  n=$(longhorn_unhealthy)
  [[ $n == 0 ]] || { echo "!!! Longhorn is not healthy before the upgrade ($([[ $n == -1 ]] && echo 'no answer' || echo "$n volume(s) not healthy")): fix that first"; exit 1; }
fi

want=" $* "
while read -r name role ip _ _; do
  [[ $# -gt 0 && "$want" != *" $name "* ]] && continue
  # The running schematic ID is the version of the virtual "schematic" extension
  current=$(talosctl -n "$ip" get extensions -o json </dev/null 2>/dev/null |
    jq -r 'select(.spec.metadata.name=="schematic") | .spec.metadata.version' || true)
  running=$(talosctl -n "$ip" version --short </dev/null 2>/dev/null | awk '/Tag:/{t=$2} END{print t}')
  if [[ "$current" == "$SCHEMATIC" && "$running" == "$TALOS_VERSION" ]]; then
    echo ">>> $name: already on $TALOS_VERSION / ${SCHEMATIC:0:12} - skipping"
    continue
  fi
  echo ">>> $name ($ip, $role): ${running:-?} / ${current:0:12} -> $TALOS_VERSION / ${SCHEMATIC:0:12}"
  $PLAN && continue
  talosctl -n "$ip" upgrade --image "$INSTALLER" --wait --timeout 15m </dev/null
  echo ">>> $name: waiting for cluster health"
  talosctl -n "$(cp_ips | head -1)" health --wait-timeout 10m </dev/null >/dev/null 2>&1
  echo "    healthy"
  [[ $role == worker ]] && wait_longhorn
done < <(nodes | sort -k2,2 -r -s)   # controlplane before worker
