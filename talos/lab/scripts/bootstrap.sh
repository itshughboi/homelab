#!/usr/bin/env bash
# Bootstrap etcd on the first control plane, fetch kubeconfig, install Cilium,
# then wait for the cluster to be healthy. Safe to re-run.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
CP1=$(cp_ips | head -1)

echo ">>> Waiting for $CP1 to come up installed"
until talosctl -e "$CP1" -n "$CP1" version --short >/dev/null 2>&1; do sleep 5; done

echo ">>> Bootstrapping etcd on $CP1"
if ! out=$(talosctl -n "$CP1" bootstrap 2>&1); then
  [[ "$out" == *AlreadyExists* ]] && echo "    already bootstrapped" || { echo "$out"; exit 1; }
fi

echo ">>> Waiting for the Kubernetes API on the VIP ($VIP)"
talosctl -n "$CP1" kubeconfig "$KUBECONFIG" --force >/dev/null
until kubectl get --raw /readyz >/dev/null 2>&1; do sleep 5; done

echo ">>> Installing Cilium $CILIUM_VERSION"
helm repo add cilium https://helm.cilium.io >/dev/null 2>&1 || true
helm repo update cilium >/dev/null
helm upgrade --install cilium cilium/cilium -n kube-system \
  --version "$CILIUM_VERSION" -f "$LAB_DIR/cilium/values.yaml" --wait --timeout 10m
kubectl apply -f "$LAB_DIR/cilium/lb-pool.yaml"

echo ">>> Cluster health"
talosctl -n "$CP1" health --wait-timeout 10m
kubectl get nodes -o wide

# Everyday credential (runbook 4.10): role os:reader can look but not change anything or read
# secrets. `config new` asks a node to sign it, so it needs this running cluster and the admin
# talosconfig. Renew (1 year): delete the file and re-run this script.
READER="$RENDERED/talosconfig-reader"
if [[ ! -f "$READER" ]]; then
  echo ">>> Read-only talosconfig: $READER"
  talosctl -n "$CP1" config new "$READER" --roles os:reader --crt-ttl 8760h
  # shellcheck disable=SC2046  # one argument per control-plane IP is intended
  talosctl --talosconfig "$READER" config endpoint $(cp_ips)
  talosctl --talosconfig "$READER" config node "$CP1"
fi
