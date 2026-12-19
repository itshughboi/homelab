"""Sign one certificate request with the lab CA (ansible/playbooks/ubuntu/lab-tls).

Runs on the controller. The CA key comes on stdin (from sops) and is never written anywhere;
the request comes as an argument (it is public). Prints the certificate (PEM).
Only the request's public key is used: the name, the addresses and what the certificate may do
come from the arguments (the inventory), not from the request.

  sops -d --extract '["ca_key"]' lab-ca.sops.yaml | python3 sign.py CA_CRT CSR_B64 NAME KIND DAYS [SAN ...]
  KIND: client, server, or peer (both: each side dials the other). SAN: dns:<name> or ip:<address>.
"""
import base64
import datetime
import ipaddress
import sys

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.x509.oid import ExtendedKeyUsageOID, NameOID

ca_crt_path, csr_b64, name, kind, days, *sans = sys.argv[1:]
ca_key = serialization.load_pem_private_key(sys.stdin.buffer.read(), password=None)
with open(ca_crt_path, "rb") as f:
    ca = x509.load_pem_x509_certificate(f.read())
csr = x509.load_pem_x509_csr(base64.b64decode(csr_b64))
if not csr.is_signature_valid:
    sys.exit("the request's signature is not valid")
alt = [x509.DNSName(name)]
for s in sans:
    k, v = s.split(":", 1)
    alt.append(x509.IPAddress(ipaddress.ip_address(v)) if k == "ip" else x509.DNSName(v))
now = datetime.datetime.now(datetime.timezone.utc)
server, client = ExtendedKeyUsageOID.SERVER_AUTH, ExtendedKeyUsageOID.CLIENT_AUTH
eku = {"client": [client], "server": [server], "peer": [server, client]}[kind]
cert = (
    x509.CertificateBuilder()
    .subject_name(x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, name)]))
    .issuer_name(ca.subject)
    .public_key(csr.public_key())
    .serial_number(x509.random_serial_number())
    .not_valid_before(now - datetime.timedelta(minutes=5))
    .not_valid_after(now + datetime.timedelta(days=int(days)))
    .add_extension(x509.BasicConstraints(ca=False, path_length=None), critical=True)
    .add_extension(x509.KeyUsage(digital_signature=True, key_encipherment=False, content_commitment=False,
                                 data_encipherment=False, key_agreement=True, key_cert_sign=False,
                                 crl_sign=False, encipher_only=False, decipher_only=False), critical=True)
    .add_extension(x509.ExtendedKeyUsage(eku), critical=False)
    .add_extension(x509.SubjectAlternativeName(alt), critical=False)
    .add_extension(x509.AuthorityKeyIdentifier.from_issuer_public_key(ca.public_key()), critical=False)
    .add_extension(x509.SubjectKeyIdentifier.from_public_key(csr.public_key()), critical=False)
    .sign(ca_key, hashes.SHA256())
)
sys.stdout.write(cert.public_bytes(serialization.Encoding.PEM).decode())
