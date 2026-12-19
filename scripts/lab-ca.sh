#!/usr/bin/env bash
# The lab CA: the private certificate authority that signs every host's certificate for
# machine-to-machine TLS (ansible/playbooks/ubuntu/lab-tls; Loki first). Run once, on the Mac.
#
#   ansible/files/lab-ca.crt   the CA certificate (public: every host trusts it)
#   ansible/lab-ca.sops.yaml   the CA's private key, encrypted (homelab + Mac keys): only the
#                              lab-tls playbook decrypts it, on the controller, to sign
#
#   scripts/lab-ca.sh        make the CA (refuses if it exists: a new CA means new certificates
#                            everywhere; to replace it, delete both files first, on purpose)
#
# The key goes from openssl straight into sops and is never printed; the plain copy lives in a
# 700 temp folder that is removed at the end. EC P-256, valid 10 years, may only sign host
# certificates (pathlen 0).
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
crt=ansible/files/lab-ca.crt key=ansible/lab-ca.sops.yaml
[[ -e $crt || -e $key ]] && { echo "the lab CA exists already ($crt, $key)"; exit 1; }
for c in sops openssl; do command -v $c >/dev/null || { echo "needs $c"; exit 1; }; done
d=$(mktemp -d); trap 'rm -rf "$d"' EXIT
chmod 700 "$d"
openssl genpkey -algorithm EC -pkeyopt ec_paramgen_curve:P-256 -out "$d/ca.key" 2>/dev/null
openssl req -x509 -new -key "$d/ca.key" -sha256 -days 3650 -subj "/CN=hughboi lab CA/O=hughboi homelab" \
  -addext "basicConstraints=critical,CA:TRUE,pathlen:0" -addext "keyUsage=critical,keyCertSign,cRLSign" \
  -addext "subjectKeyIdentifier=hash" -out "$crt"
{ echo "ca_key: |"; sed 's/^/  /' "$d/ca.key"; } > "$d/key.yaml"
sops -e --input-type yaml --output-type yaml --filename-override "$key" "$d/key.yaml" > "$d/out"
mv "$d/out" "$key"
echo "wrote $crt and $key (encrypted). Commit both."
