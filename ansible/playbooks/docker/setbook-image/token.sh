#!/usr/bin/env bash
# Writes registry.sops.yaml next to this script: the Gitea token setbook-image pushes with.
# Make the token in Gitea: Settings, Applications, "Generate New Token", scope package: Read and Write.
# Run from the repo, on the Mac (your age key):  ansible/playbooks/docker/setbook-image/token.sh
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
read -rsp "Gitea token (write:package): " tok; echo
[[ -n $tok ]] || { echo "no token given"; exit 1; }
cd "$here/../../../.."
printf 'gitea_package_token: %s\n' "$tok" | sops encrypt --filename-override ansible/playbooks/docker/setbook-image/registry.sops.yaml \
  --input-type yaml --output-type yaml /dev/stdin > ansible/playbooks/docker/setbook-image/registry.sops.yaml
unset tok
echo "wrote ansible/playbooks/docker/setbook-image/registry.sops.yaml: commit it"
