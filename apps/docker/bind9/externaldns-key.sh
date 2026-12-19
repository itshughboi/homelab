#!/usr/bin/env bash
# ExternalDNS's own TSIG key (key "externaldns"), which may only change names under talos.hughboi.cc
# (named.conf.local, update-policy). Audit S-15: before this, ExternalDNS held the full-zone key
# (tsig-key), so the cluster could rewrite any record in hughboi.cc.
#
# Writes two files from ONE new secret, both encrypted; the secret goes from openssl straight into
# sops and is never printed or written in plain text anywhere but a 600 temp file that is removed:
#   apps/docker/bind9/named.conf.externaldns.sops        the BIND key block (bind9-deploy installs it)
#   apps/kubernetes/talos/platform/bind9-tsig.sops.yaml  the Secret ExternalDNS reads (ksops)
#
#   apps/docker/bind9/externaldns-key.sh          make it (refuses if the BIND file exists)
#   apps/docker/bind9/externaldns-key.sh rotate   a new secret in both places
#
# Then commit both files and merge. Until bind9-deploy has run, ExternalDNS's updates are refused
# (it logs errors, changes nothing); records already in the zone keep answering.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
bind=apps/docker/bind9/named.conf.externaldns.sops
k8s=apps/kubernetes/talos/platform/bind9-tsig.sops.yaml
case ${1:-make} in
  make) [[ -e $bind ]] && { echo "$bind exists already (use: rotate)"; exit 1; } ;;
  rotate) ;;
  *) sed -n '2,15p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;;
esac
{ command -v sops && command -v openssl; } >/dev/null || { echo "needs sops and openssl"; exit 1; }
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
chmod 700 "$d"
# hmac-sha256 with a 256-bit secret: the same thing tsig-keygen makes
s=$(openssl rand -base64 32)
printf 'key "externaldns" {\n    algorithm hmac-sha256;\n    secret "%s";\n};\n' "$s" > "$d/bind"
printf 'apiVersion: v1\nkind: Secret\ntype: Opaque\nmetadata:\n    name: bind9-tsig\n    namespace: external-dns\ndata:\n    secret: %s\n' "$(printf %s "$s" | base64 | tr -d '\n')" > "$d/k8s.yaml"
unset s
sops -e --input-type binary --output-type binary --filename-override "$bind" "$d/bind" > "$d/bind.enc"
sops -e --input-type yaml --output-type yaml --filename-override "$k8s" "$d/k8s.yaml" > "$d/k8s.enc"
mv "$d/bind.enc" "$bind"; mv "$d/k8s.enc" "$k8s"
echo "wrote $bind and $k8s (encrypted, same new secret). Commit both; bind9-deploy installs the BIND half, Argo CD the Secret."
