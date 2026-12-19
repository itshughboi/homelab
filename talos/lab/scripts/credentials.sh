#!/usr/bin/env bash
# credentials.sh: writes the cluster's two admin credentials on the machine it runs on, into
# talos/lab/rendered/ (git-ignored, mode 600), where env.sh points TALOSCONFIG and KUBECONFIG:
#   talosconfig  from the OpenTofu state (scripts/tofu.sh talos output), so nothing is copied
#                between machines
#   kubeconfig   from the cluster itself (talosctl kubeconfig): a new client certificate, 1 year
#
#   talos/lab/scripts/credentials.sh
#
# Run it where cluster work is done from: Athena (the bastion; ansible/playbooks/ubuntu/cluster-access
# runs it there) or the Mac. Safe to run again: it replaces both files, which is also how they are
# renewed (docs/9-talos/12-Operations.md, 12.10). It prints no secret.
# Needs: tofu, sops with the age key, talosctl, kubectl, and a route to VLAN 30.
set -euo pipefail
source "$(dirname "$0")/../env.sh"
REPO=$(cd "$LAB_DIR/../.." && pwd)
for bin in tofu sops talosctl kubectl; do command -v "$bin" >/dev/null || { echo "$bin not found"; exit 1; }; done
umask 077
mkdir -p "$RENDERED"; chmod 700 "$RENDERED"
"$REPO/scripts/tofu.sh" talos output talosconfig "$TALOSCONFIG"
[[ -s $TALOSCONFIG ]] || { echo "no talosconfig was written to $TALOSCONFIG"; exit 1; }
CP1=$(cp_ips | head -1)
talosctl -n "$CP1" kubeconfig "$KUBECONFIG" --force >/dev/null
chmod 600 "$TALOSCONFIG" "$KUBECONFIG"
kubectl get --raw /readyz >/dev/null || { echo "the new kubeconfig does not reach the cluster at $ENDPOINT"; exit 1; }
echo "cluster credentials written to $RENDERED (talosconfig, kubeconfig); the cluster answers at $ENDPOINT"
