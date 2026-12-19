#!/usr/bin/env bash
# The Talos Alertmanager's certificate for its gossip with the central Alertmanager (port 9094, mutual
# TLS), signed by the lab CA. The central one's half is made on the monitor VM by the lab-tls playbook.
# Run on the Mac; run it again to renew (a new key and certificate each time).
#
#   scripts/alertmanager-peer-cert.sh            make or renew the Secret, then commit it
#   scripts/alertmanager-peer-cert.sh --expiry   when does the one in git expire
#
# Writes apps/kubernetes/talos/platform/alertmanager-gossip-tls.sops.yaml (ca.crt, tls.crt, tls.key);
# Argo CD applies it. Valid 365 days, and nothing renews it by itself: the monthly lab-tls job only
# renews certificates that live on hosts.
#
# The certificate is server and client in one, for the name alertmanager-gossip, which both sides
# check. The keys go through pipes into openssl, sign.py and sops; the new key's plain copy lives in a
# 700 temp folder that is removed at the end, and nothing is printed.
#
# LAB_CA_CRT, LAB_CA_KEY and OUT point it at other files (a test with a throwaway CA).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
ca_crt=${LAB_CA_CRT:-ansible/files/lab-ca.crt} ca_key=${LAB_CA_KEY:-ansible/lab-ca.sops.yaml}
name=alertmanager-gossip-tls
rule=apps/kubernetes/talos/platform/$name.sops.yaml   # the path .sops.yaml picks the recipients by
out=${OUT:-$rule}
for c in sops openssl python3; do command -v "$c" >/dev/null || { echo "needs $c"; exit 1; }; done

case ${1:-} in
  --expiry) sops -d --input-type yaml --output-type yaml --extract '["stringData"]["tls.crt"]' "$out" | openssl x509 -noout -enddate; exit ;;
  '') ;;
  *) echo "usage: $0 [--expiry]"; exit 2 ;;
esac
python3 -c 'import cryptography' 2>/dev/null || { echo "needs the Python package cryptography"; exit 1; }

d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
chmod 700 "$d"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$d/tls.key" 2>/dev/null
csr=$(openssl req -new -key "$d/tls.key" -subj /CN=talos-alertmanager | openssl base64 -A)
sops -d --extract '["ca_key"]' "$ca_key" \
  | python3 ansible/playbooks/ubuntu/lab-tls/files/sign.py "$ca_crt" "$csr" \
      talos-alertmanager peer 365 dns:alertmanager-gossip ip:10.10.30.74 > "$d/tls.crt"
openssl verify -CAfile "$ca_crt" "$d/tls.crt" >/dev/null

{
  printf 'apiVersion: v1\nkind: Secret\nmetadata:\n  name: %s\n  namespace: monitoring\ntype: Opaque\nstringData:\n' "$name"
  for f in ca.crt tls.crt tls.key; do
    src=$d/$f; [[ $f == ca.crt ]] && src=$ca_crt
    printf '  %s: |\n' "$f"; sed 's/^/    /' "$src"
  done
} | sops -e --input-type yaml --output-type yaml --filename-override "$rule" /dev/stdin > "$d/out"
mv "$d/out" "$out"
echo "wrote $out (encrypted), $(openssl x509 -in "$d/tls.crt" -noout -enddate). Commit it."
