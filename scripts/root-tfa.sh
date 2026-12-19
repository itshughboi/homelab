#!/usr/bin/env bash
# Does root@pam still have a second factor on every Proxmox installation and on PBS? root@pam is
# the one password login left (the emergency login for when Pocket ID is down); its TOTP was set up
# by hand on 2026-12-01 (docs/5-security/Controls.md). This only reads.
#
#   scripts/root-tfa.sh        one line per host; exit 0 all have TOTP and recovery keys,
#                              1 one of them is missing somewhere, 2 a host could not be read
#
# Reads over SSH as root: from the Mac with ~/.ssh/homelab-mac_id_ed25519; from the hourly drift
# check on Athena with its read-only key (SSH_KEY=~/.ssh/homelab-drift_ed25519), which root on the
# hosts accepts only for these read commands (ansible/playbooks/ubuntu/config-drift).
# A second factor is TOTP, WebAuthn or YubiKey; recovery keys are checked separately (they are how
# you get in when the phone is lost). Hosts: PVE_HOSTS and PBS_HOSTS override the defaults.
set -uo pipefail
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
PVE_HOSTS=${PVE_HOSTS:-"root@10.10.10.1 root@10.10.10.2"}   # pve-srv-1; the mini-PC cluster (shared /etc/pve)
PBS_HOSTS=${PBS_HOSTS:-"root@10.10.10.6"}
command -v jq >/dev/null || { echo "needs jq"; exit 2; }
worst=0
check() { # host command
  # Only stdout is the answer: Proxmox writes warnings about its own config to stderr (an access
  # entry for a token that was deleted, say), and those are not a reason for this check to fail.
  local out err
  err=$(mktemp)
  if ! out=$(ssh -o BatchMode=yes -o ConnectTimeout=8 -i "$KEY" "$1" "$2" </dev/null 2>"$err"); then
    echo "$1: could not read: $(cat "$err" - <<<"$out" | head -c 200)"; rm -f "$err"; worst=2; return
  fi
  [[ -s $err ]] && echo "$1: note: $(head -c 200 "$err" | tr '\n' ' ')"
  rm -f "$err"
  out=$(sed -n '/^[[:space:]]*\[/,$p' <<<"$out")   # and from where the list starts, should a warning come on stdout
  local factors recovery
  factors=$(jq -r '[.[] | select(.type == "totp" or .type == "webauthn" or .type == "yubico" or .type == "u2f")] | length' <<<"$out" 2>/dev/null) \
    || { echo "$1: unexpected answer: $(head -c 200 <<<"$out")"; worst=2; return; }
  recovery=$(jq -r '[.[] | select(.type == "recovery")] | length' <<<"$out")
  if (( factors > 0 && recovery > 0 )); then echo "$1: root@pam has $factors second factor(s) and recovery keys"
  else
    echo "$1: root@pam MISSING: $( ((factors > 0)) || printf 'second factor ' )$( ((recovery > 0)) || printf 'recovery keys' )"
    (( worst < 1 )) && worst=1
  fi
}
for h in $PVE_HOSTS; do check "$h" 'pvesh get /access/tfa/root@pam --output-format json'; done
for h in $PBS_HOSTS; do check "$h" 'proxmox-backup-manager user tfa list root@pam --output-format json'; done
exit $worst
