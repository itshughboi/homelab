#!/usr/bin/env bash
# Does a password match root on the Proxmox hosts, and the install password hash?
# Asks in a hidden macOS popup (hidden terminal prompt elsewhere). Each host compares it with its
# own /etc/shadow hash (sent over SSH on stdin); the install hash is decrypted locally with your
# age key and compared. Nothing is printed, logged or saved: only "matches" / "does NOT match".
#
#   scripts/check-root-password.sh                     # pve-srv-1, -2, -3 + install hash
#   HOSTS="10.10.10.4" scripts/check-root-password.sh  # other hosts
# Runbook: docs/2-proxmox/pve/Root-Password.md
set -u
cd "$(dirname "${BASH_SOURCE[0]}")/.." || exit 1
KEY=${SSH_KEY:-~/.ssh/homelab-mac_id_ed25519}
U=${CHECK_USER:-root}   # tests only
if [ -n "${CHECK_PW:-}" ]; then P=$CHECK_PW
elif [ "$(uname)" = Darwin ]; then
  P=$(osascript -e 'text returned of (display dialog "Password to check against root on the Proxmox hosts:" default answer "" with hidden answer with title "Root password check" buttons {"Cancel", "Check"} default button "Check")' 2>/dev/null) || { echo "Cancelled."; exit 0; }
else read -rsp "Password to check (hidden): " P; echo; fi

REMOTE='perl -e '\''local $/; my $p = <STDIN>; my $h = (getpwnam($ARGV[0]))[1]; print((defined $h && crypt($p, $h) eq $h) ? "matches" : "does NOT match")'\'' '
rc=0
for h in ${HOSTS:-10.10.10.1 10.10.10.2 10.10.10.3}; do
  r=$(printf %s "$P" | ssh -o BatchMode=yes -o IdentitiesOnly=yes -i "$KEY" root@$h "$REMOTE $U" 2>&1)
  echo "$h: $r"; [ "$r" = matches ] || rc=1
done
if [ -z "${HOSTS:-}" ]; then
  printf %s "$P" | bootstrap/set-root-password.sh --verify || rc=1
fi
unset P
exit $rc
