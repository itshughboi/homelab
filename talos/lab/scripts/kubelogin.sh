#!/usr/bin/env bash
# kubelogin.sh: adds a Pocket ID login to the kubeconfig in talos/lab/rendered/ (git-ignored),
# next to the admin certificate that credentials.sh writes:
#   user and context "pocket": kubectl asks kubelogin for a token from the Pocket ID client
#   "Talos kubectl" (public, PKCE: no secret anywhere). The first command opens the browser for the
#   passkey; after that it renews quietly.
#
#   talos/lab/scripts/kubelogin.sh
#   kubectl --context pocket auth whoami          # or: kubectl config use-context pocket
#
# The client ID is the "Talos kubectl" audience in talos/lab/patches/controlplane.yaml (written by
# apps/kubernetes/talos/platform/headlamp/pocket-client.sh). Run it again after credentials.sh, which
# rewrites the kubeconfig. Needs kubectl and kubelogin (brew install int128/kubelogin/kubelogin; the dotfiles infra Brewfile has it. Not core "kubelogin": that is Azure's). The admin context
# stays the default: it works when Pocket ID doesn't.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
command -v kubectl-oidc_login >/dev/null || { echo "kubelogin not found: brew install int128/kubelogin/kubelogin"; exit 1; }
[[ -s $KUBECONFIG ]] || { echo "no kubeconfig at $KUBECONFIG: run talos/lab/scripts/credentials.sh first"; exit 1; }
id=$(awk '/# Talos kubectl$/ {print $2}' "$LAB_DIR/patches/controlplane.yaml")
[[ $id =~ ^[0-9a-f-]{36}$ ]] || { echo "no Talos kubectl client ID in patches/controlplane.yaml: run apps/kubernetes/talos/platform/headlamp/pocket-client.sh"; exit 1; }
cluster=$(kubectl config view --minify -o jsonpath='{.clusters[0].name}')
kubectl config set-credentials pocket \
  --exec-api-version=client.authentication.k8s.io/v1 --exec-interactive-mode=IfAvailable \
  --exec-command=kubectl --exec-arg=oidc-login --exec-arg=get-token \
  --exec-arg=--oidc-issuer-url=https://pocket.hughboi.cc --exec-arg="--oidc-client-id=$id" \
  --exec-arg=--oidc-pkce-method=S256 \
  --exec-arg=--oidc-extra-scope=profile --exec-arg=--oidc-extra-scope=email --exec-arg=--oidc-extra-scope=groups >/dev/null
kubectl config set-context pocket --cluster="$cluster" --user=pocket >/dev/null
chmod 600 "$KUBECONFIG"
echo "added context \"pocket\" to $KUBECONFIG; try: kubectl --context pocket auth whoami"
