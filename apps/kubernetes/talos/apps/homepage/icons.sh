#!/usr/bin/env bash
# The tiles' logos, small and served by us: config/icons/, made from the names in config/services.yaml
# and config/bookmarks.yaml.
#   apps/kubernetes/talos/apps/homepage/icons.sh      after adding a tile (on the Mac: uses sips)
# From a public CDN they were 900 KB of 512-pixel pictures for 28-pixel places, and every visit told it.
# Add each new file to kustomization.yaml (homepage-icons); the script says when one is missing there.
set -euo pipefail
cd "$(dirname "$0")"; mkdir -p config/icons; tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
for ic in $(sed -nE 's/^ +icon: (\/icons\/)?([a-z0-9.-]+).*/\2/p' config/services.yaml config/bookmarks.yaml | sort -u); do
  case $ic in mdi-*) f=$ic.svg u=npm/@mdi/svg@7.4.47/svg/${ic#mdi-}.svg ;; *) f=$ic u=gh/homarr-labs/dashboard-icons/${ic##*.}/$ic ;; esac
  if [[ ! -s config/icons/$f ]]; then
    curl -fsS -o "$tmp/$f" "https://cdn.jsdelivr.net/$u"
    [[ $f == *.png ]] && sips -Z 64 "$tmp/$f" >/dev/null
    mv "$tmp/$f" "config/icons/$f"; echo "+ $f"
  fi
  grep -q "config/icons/$f\$" kustomization.yaml || echo "not in kustomization.yaml: - config/icons/$f"
done
