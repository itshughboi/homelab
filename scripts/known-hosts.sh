#!/usr/bin/env bash
# The SSH host keys Semaphore's Ansible trusts: ansible/known_hosts, one line per key, for every
# address in ansible/inventories/hosts.ini (ansible_host=...). Semaphore mounts it as its system-wide
# known_hosts and checks host keys (apps/docker/semaphore, audit S-05).
#
#   scripts/known-hosts.sh            scan every host, write ansible/known_hosts, show what changed
#
# Run it after a host is rebuilt (it has a new key) or added, then commit and merge. A host that
# doesn't answer keeps its old lines and is listed at the end. Read the diff before committing: a
# changed key you didn't expect is what this check exists to catch.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=ansible/known_hosts
inv=ansible/inventories/hosts.ini
command -v ssh-keyscan >/dev/null || { echo "needs ssh-keyscan"; exit 1; }
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
missing=()
for ip in $(grep -o 'ansible_host=[0-9.]*' "$inv" | cut -d= -f2 | sort -u -t. -k1,1n -k2,2n -k3,3n -k4,4n); do
  if keys=$(ssh-keyscan -T 5 -t ed25519,ecdsa,rsa "$ip" 2>/dev/null) && [[ -n $keys ]]; then
    printf '%s\n' "$keys" | sort >> "$tmp"
  else
    missing+=("$ip")
    [[ -f $out ]] && grep "^$ip " "$out" >> "$tmp" || true
  fi
done
{
  echo "# SSH host keys of every host in ansible/inventories/hosts.ini, written by scripts/known-hosts.sh."
  echo "# Semaphore checks host keys against this file (apps/docker/semaphore). Don't edit by hand."
  cat "$tmp"
} > "$out.new"
if [[ -f $out ]]; then diff -u "$out" "$out.new" || true; fi
mv "$out.new" "$out"
echo "wrote $out: $(grep -vc '^#' "$out") keys"
((${#missing[@]} == 0)) || echo "no answer (old lines kept, if any): ${missing[*]}"
