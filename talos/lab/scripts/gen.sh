#!/usr/bin/env bash
# Render one machine config per node into rendered/ and validate each.
# Secrets come from secrets.sops.yaml (created on first run).
set -euo pipefail
source "$(dirname "$0")/../env.sh"
cd "$LAB_DIR"
mkdir -p "$RENDERED"

grep -q "image: $INSTALLER" patches/common.yaml ||
  { echo "ERROR: installer image in patches/common.yaml != $INSTALLER (env.sh)"; exit 1; }

if [[ ! -f secrets.sops.yaml ]]; then
  echo ">>> No secrets.sops.yaml - generating new cluster secrets"
  talosctl gen secrets -o "$RENDERED/secrets.yaml"
  sops -e --filename-override secrets.sops.yaml "$RENDERED/secrets.yaml" > secrets.sops.yaml
else
  sops -d secrets.sops.yaml > "$RENDERED/secrets.yaml"
fi
trap 'rm -f "$RENDERED/secrets.yaml"' EXIT

talosctl gen config "$CLUSTER_NAME" "$ENDPOINT" \
  --talos-version "$TALOS_VERSION" \
  --with-secrets "$RENDERED/secrets.yaml" \
  --with-docs=false --with-examples=false \
  --config-patch @patches/common.yaml \
  --config-patch-control-plane @patches/controlplane.yaml \
  --config-patch-worker @patches/worker.yaml \
  --output-dir "$RENDERED" --force

# shellcheck disable=SC2046  # one argument per control-plane IP is intended
talosctl config endpoint $(cp_ips) --talosconfig "$TALOSCONFIG"
talosctl config node "$(cp_ips | head -1)" --talosconfig "$TALOSCONFIG"

while read -r name role _ _ _; do
  talosctl machineconfig patch "$RENDERED/$role.yaml" \
    --patch "@nodes/$name.yaml" -o "$RENDERED/$name.yaml"
  talosctl validate --config "$RENDERED/$name.yaml" --mode metal --strict
  echo "    $name.yaml OK"
done < <(nodes)
