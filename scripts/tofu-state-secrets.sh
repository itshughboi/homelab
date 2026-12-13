#!/usr/bin/env bash
# tofu-state-secrets.sh: the secrets of OpenTofu's state database (apps/docker/tofu-state), made
# once at random and written straight into SOPS: never printed, never on disk in plaintext.
#
#   apps/docker/tofu-state/.env.sops   POSTGRES_PASSWORD   for the container (Athena's key decrypts it at deploy)
#   opentofu/backend.sops.yaml         pg_password         the same password, for whoever runs tofu
#                                      state_passphrase    OpenTofu's state encryption key
#
# Runs on any machine with sops: encrypting only needs the public keys in .sops.yaml. Refuses to
# overwrite either file: a new passphrase would lock every state out (rotating the password is in
# apps/docker/tofu-state/README.md). Stages both files; commit them.
#
#   scripts/tofu-state-secrets.sh
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
env_file=apps/docker/tofu-state/.env.sops
backend_file=opentofu/backend.sops.yaml
for f in "$env_file" "$backend_file"; do
  [[ ! -e $f ]] || { echo "$f exists already: not overwriting it"; exit 1; }
done
for c in sops openssl; do command -v $c >/dev/null || { echo "$c not found"; exit 1; }; done

# Hex: no characters that need escaping in a connection string.
pw=$(openssl rand -hex 32)
pp=$(openssl rand -hex 32)
# --filename-override with the full path, so .sops.yaml's path_regex matches on every sops version.
printf 'POSTGRES_PASSWORD=%s\n' "$pw" \
  | sops --encrypt --input-type dotenv --output-type dotenv --filename-override "$PWD/$env_file" /dev/stdin > "$env_file.new"
printf 'pg_password: %s\nstate_passphrase: %s\n' "$pw" "$pp" \
  | sops --encrypt --input-type yaml --output-type yaml --filename-override "$PWD/$backend_file" /dev/stdin > "$backend_file.new"
unset pw pp
mv "$env_file.new" "$env_file"
mv "$backend_file.new" "$backend_file"
git add "$env_file" "$backend_file"
echo "wrote and staged $env_file and $backend_file: commit them"
