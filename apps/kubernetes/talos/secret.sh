#!/usr/bin/env bash
# Encrypted secrets for the Talos cluster: SOPS + age, decrypted in-cluster by Argo CD (KSOPS).
# This is the ONLY way secrets get into the cluster - no hand-made `kubectl create secret`.
#
#   secret.sh put    <dir> <namespace> <name> KEY [KEY...]  prompt for each value (hidden) and
#                                                          write <dir>/<name>.sops.yaml
#   secret.sh import <dir> <namespace> <name>              encrypt an existing in-cluster Secret
#   secret.sh edit   <file.sops.yaml>                      change values in your $EDITOR (sops)
#   secret.sh argocd-repo                                  Argo CD's read-only Gitea token (bootstrap/)
#   secret.sh snmp-v3 <dir> <namespace> <name> <auth>      SNMP v3 user for snmp_exporter: prompts
#                                                          username + passwords, writes key <auth>.yml
#
#   e.g. secret.sh put platform cert-manager cloudflare-token-secret cloudflare-token
#
# <dir> is relative to this folder (an app folder like apps/vaultwarden, or "platform").
# Plaintext never touches disk: values go straight from the prompt/cluster into sops.
# Recipients come from the repo's .sops.yaml (your age keys + the cluster's key).
# Then commit the .sops.yaml file; Argo CD applies it.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
cmd=${1:-}; shift || true

wire_ksops() {  # make <dir>/ksops.yaml list every *.sops.yaml and reference it from kustomization.yaml
  local dir=$1 files
  files=$(cd "$dir" && ls *.sops.yaml 2>/dev/null | sort)
  {
    echo "# Decrypts the SOPS files below at build time (Argo CD repo-server has ksops + the cluster key)."
    echo "apiVersion: viaduct.ai/v1"
    echo "kind: ksops"
    echo "metadata:"
    echo "  name: secrets"
    echo "  annotations:"
    echo "    config.kubernetes.io/function: |"
    echo "      exec:"
    echo "        path: ksops"
    echo "files:"
    for f in $files; do echo "  - ./$f"; done
  } > "$dir/ksops.yaml"
  if ! grep -q '^generators:' "$dir/kustomization.yaml"; then
    printf 'generators:\n  - ksops.yaml\n' >> "$dir/kustomization.yaml"
  fi
}

encrypt_to() {  # stdin = Secret YAML -> <dir>/<name>.sops.yaml
  local dir=$1 name=$2 out="$HERE/$1/$2.sops.yaml"
  sops -e --input-type yaml --output-type yaml \
    --filename-override "apps/kubernetes/talos/$dir/$name.sops.yaml" /dev/stdin > "$out.tmp"
  mv "$out.tmp" "$out"
  echo "wrote $dir/$name.sops.yaml ($(grep -c 'recipient: age1' "$out") recipients)"
  [[ -f "$HERE/$dir/kustomization.yaml" ]] && wire_ksops "$HERE/$dir"
  return 0
}

case $cmd in
  put)
    dir=$1 ns=$2 name=$3; shift 3
    [[ $# -gt 0 ]] || { echo "need at least one KEY"; exit 1; }
    env_lines=""
    for key in "$@"; do
      read -rsp "$key: " val; echo
      env_lines+="$key=$val"$'\n'
    done
    printf '%s' "$env_lines" | kubectl create secret generic "$name" -n "$ns" \
      --from-env-file=/dev/stdin --dry-run=client -o yaml | encrypt_to "$dir" "$name"
    ;;
  import)
    dir=$1 ns=$2 name=$3
    kubectl -n "$ns" get secret "$name" -o json |
      jq '{apiVersion, kind, type, metadata: {name: .metadata.name, namespace: .metadata.namespace}, data}' |
      python3 -I -c 'import sys,json,yaml; print(yaml.safe_dump(json.load(sys.stdin), sort_keys=False))' |
      encrypt_to "$dir" "$name"
    ;;
  edit)
    sops "$1"
    ;;
  snmp-v3)
    # snmp_exporter auth config (SHA + AES, authPriv) as one file in a Secret, e.g. the Synology:
    #   secret.sh snmp-v3 apps/storage-exporters storage-exporters snmp-auth synology_v3
    dir=$1 ns=$2 name=$3 auth=$4
    read -rp "SNMP v3 username: " user
    read -rsp "Auth password (SHA): " apw; echo
    read -rsp "Privacy password (AES): " ppw; echo
    [[ -n $user && -n $apw && -n $ppw ]] || { echo "all three are required"; exit 1; }
    AUTH=$auth U=$user A=$apw P=$ppw python3 -I -c '
import json, os
y = "auths:\n  %s:\n    version: 3\n    security_level: authPriv\n    username: %s\n    password: %s\n    auth_protocol: SHA\n    priv_protocol: AES\n    priv_password: %s\n" % (
    os.environ["AUTH"], json.dumps(os.environ["U"]), json.dumps(os.environ["A"]), json.dumps(os.environ["P"]))
print(y, end="")' | kubectl create secret generic "$name" -n "$ns" \
      --from-file="$auth.yml=/dev/stdin" --dry-run=client -o yaml | encrypt_to "$dir" "$name"
    unset apw ppw
    ;;
  argocd-repo)
    # Repository credential Argo CD uses to read the homelab repo (Gitea, direct IP). Gitea:
    # Settings > Applications > token with "repository: Read" only. People-only encryption
    # (bootstrap/), applied by deploy.sh before Argo CD can decrypt anything itself.
    read -rp "Gitea username [hughboi]: " user; user=${user:-hughboi}
    read -rsp "Gitea read token: " tok; echo
    printf 'url=http://10.10.10.8:3000/hughboi/homelab.git\ntype=git\nusername=%s\npassword=%s\n' "$user" "$tok" |
      kubectl create secret generic homelab-repo -n argocd --from-env-file=/dev/stdin --dry-run=client -o yaml |
      kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml |
      encrypt_to bootstrap homelab-repo
    ;;
  *)
    sed -n '2,17p' "$0"; exit 1 ;;
esac
