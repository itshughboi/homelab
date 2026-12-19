#!/usr/bin/env bash
# The TSIG key the secondary BIND on ns2 uses to copy the zones from Athena (key "ns2-transfer").
# Writes apps/docker/bind9/named.conf.transfer.sops: the BIND key block, encrypted for the homelab
# age key (.sops.yaml), which only Athena/Semaphore can decrypt. Encrypting needs only the public
# key, so this runs on the Mac; the secret goes straight from openssl into sops and is never printed.
#
#   apps/docker/bind9/transfer-key.sh          make it (refuses if the file exists)
#   apps/docker/bind9/transfer-key.sh rotate   a new secret in its place
#
# Then commit the file and merge: bind9-deploy installs it on Athena, bind9-secondary-deploy on ns2.
# During a rotation, transfers fail between the two deploys; ns2 keeps serving its copy meanwhile.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
out=apps/docker/bind9/named.conf.transfer.sops
case ${1:-make} in
  make) [[ -e $out ]] && { echo "$out exists already (use: rotate)"; exit 1; } ;;
  rotate) ;;
  *) sed -n '2,11p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
{ command -v sops && command -v openssl; } >/dev/null || { echo "needs sops and openssl"; exit 1; }
tmp=$(mktemp); trap 'rm -f "$tmp"' EXIT
chmod 600 "$tmp"
# hmac-sha256 with a 256-bit secret: the same thing tsig-keygen makes
printf 'key "ns2-transfer" {\n    algorithm hmac-sha256;\n    secret "%s";\n};\n' "$(openssl rand -base64 32)" > "$tmp"
sops -e --input-type binary --output-type binary --filename-override "$out" "$tmp" > "$out.new"
mv "$out.new" "$out"
echo "wrote $out (encrypted). Commit it; the deploys install it on Athena and ns2."
