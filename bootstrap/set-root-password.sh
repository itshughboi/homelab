#!/usr/bin/env bash
# Set the root password that freshly installed Proxmox nodes get, without it ever being in git
# in a usable form. Prompts for the password (hidden, twice), hashes it (SHA-512 crypt) and
# encrypts the hash with age to everyone in answers/recipients.txt. Writes
# answers/root-password-hash.age; commit that file. The plain password is never written anywhere:
# save it in Vaultwarden first.
#
# At install time the answer server on pve-srv-1 (and make-isos.sh) decrypt it and put it in
# place of @ROOT_PASSWORD_HASH@ in the answer files.
#
# Needs: age, openssl 3 (Homebrew's on a Mac; any Proxmox host has both after `apt install age`).
# Usage: bootstrap/set-root-password.sh            # asks twice (hidden)
#        printf %s "$pw" | bootstrap/set-root-password.sh --stdin   # used by the root-password playbook
#        printf %s "$pw" | bootstrap/set-root-password.sh --verify  # does the file hold this password?
# Normally you don't run this directly: ansible/playbooks/proxmox/root-password sets the password on
# the nodes AND rebuilds this file from one prompt (docs/2-proxmox/pve/Root-Password.md).
set -euo pipefail
cd "$(dirname "${BASH_SOURCE[0]}")/answers"

command -v age >/dev/null || { echo "age not found (brew install age / apt install age)" >&2; exit 1; }
OPENSSL=openssl
[[ -x /opt/homebrew/opt/openssl@3/bin/openssl ]] && OPENSSL=/opt/homebrew/opt/openssl@3/bin/openssl
echo x | "$OPENSSL" passwd -6 -stdin >/dev/null 2>&1 \
  || { echo "$OPENSSL can't make SHA-512 hashes: install OpenSSL 3 (brew install openssl@3)" >&2; exit 1; }

# --verify: read a password on stdin and check that root-password-hash.age holds it (decrypts with
# AGE_KEY_FILE, default: the Mac's sops key). Prints "install hash: matches" or exits 1.
if [[ "${1:-}" == "--verify" ]]; then
  KEY=${AGE_KEY_FILE:-"$HOME/Library/Application Support/sops/age/keys.txt"}
  [[ -f "$KEY" ]] || KEY=$HOME/.config/sops/age/keys.txt
  [[ -f "$KEY" ]] || { echo "install hash: no age key to check with (set AGE_KEY_FILE)" >&2; exit 2; }
  IFS= read -r p1 || [[ -n "$p1" ]]
  stored=$(age -d -i "$KEY" root-password-hash.age) || { echo "install hash: can't decrypt with $KEY" >&2; exit 2; }
  salt=$(cut -d'$' -f3 <<<"$stored")
  computed=$(printf '%s' "$p1" | "$OPENSSL" passwd -6 -salt "$salt" -stdin)
  unset p1
  if [[ "$computed" == "$stored" ]]; then echo "install hash: matches"; exit 0; fi
  echo "install hash: does NOT match" >&2; exit 1
fi

if [[ "${1:-}" == "--stdin" ]]; then
  IFS= read -r p1 || [[ -n "$p1" ]]
  p2=$p1
else
  read -rsp "New root password for fresh installs: " p1; echo
  read -rsp "Again: " p2; echo
fi
[[ "$p1" == "$p2" ]] || { echo "They don't match." >&2; exit 1; }
[[ ${#p1} -ge 12 ]] || { echo "Use at least 12 characters (longer is better)." >&2; exit 1; }

hash=$(printf '%s' "$p1" | "$OPENSSL" passwd -6 -stdin)
unset p1 p2
printf '%s\n' "$hash" | age -a -R recipients.txt -o root-password-hash.age
unset hash
echo "Wrote bootstrap/answers/root-password-hash.age (encrypted to $(grep -c '^age1' recipients.txt) keys)."
echo "Commit it. pve-srv-1 decrypts it when the answer server starts."
