#!/usr/bin/env bash
# Gives each Pocket ID OIDC client its app's logo, so the sign-in and "authorize" pages and the
# client list show what you are signing in to.
#
#   scripts/pocket-id-logos.sh           show which logo each client would get (reads only)
#   scripts/pocket-id-logos.sh --apply   upload them
#
# Logos are the PNGs of the dashboard-icons project (the set Homepage's tiles use), fetched from
# its CDN by name. Which client gets which is the list below: a client that isn't in it, or whose
# icon the project doesn't have, is reported and left alone. Uploading again replaces the logo.
# Needs: a Pocket ID API key (Pocket ID -> Settings -> API Keys) in the macOS keychain (service
# pocket-id-api) or POCKET_ID_API_KEY in the environment; curl and python3.
set -euo pipefail
MODE=${1:-}
case $MODE in ""|--apply) ;; *) sed -n '2,12p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
ISSUER=${POCKET_ID_URL:-https://pocket.hughboi.cc}
ICONS=${ICONS_URL:-https://cdn.jsdelivr.net/gh/homarr-labs/dashboard-icons/png}

# Client name (as in Pocket ID) = icon name (dashboard-icons, without .png)
icon_for() {
  case $1 in
    "FileBrowser Quantum") echo filebrowser-quantum ;;
    "Grafana (dock-prod)"|"Talos Grafana") echo grafana ;;
    "Proxmox Backup Server") echo proxmox-backup-server ;;
    "Proxmox VE") echo proxmox ;;
    "Talos Argo CD") echo argo-cd ;;
    "Talos oauth2-proxy"|"oauth2-proxy (dock-prod)") echo oauth2-proxy ;;
    "Vaultwarden") echo vaultwarden ;;
    "Karakeep") echo karakeep ;;
    "Mealie") echo mealie ;;
    "Paperless-ngx") echo paperless-ngx ;;
    *) echo "" ;;
  esac
}

KEY=${POCKET_ID_API_KEY:-$(security find-generic-password -s pocket-id-api -w 2>/dev/null || true)}
[[ -n $KEY ]] || { read -rsp "Pocket ID API key: " KEY; echo; }
trap 'unset KEY; rm -rf "${TMP:-/nonexistent}"' EXIT
TMP=$(mktemp -d)

clients=$(curl -sS --fail-with-body -m 20 -H "X-API-KEY: $KEY" "$ISSUER/api/oidc/clients?pagination%5Blimit%5D=100" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d) if isinstance(d, dict) else d
for c in items: print(c["id"] + "\t" + c["name"])')

done=0; skipped=0
while IFS=$'\t' read -r id name; do
  [[ -n $id ]] || continue
  icon=$(icon_for "$name")
  if [[ -z $icon ]]; then echo "  no logo listed   $name"; skipped=$((skipped + 1)); continue; fi
  if ! curl -sS -f -m 20 -o "$TMP/$icon.png" "$ICONS/$icon.png" 2>/dev/null; then
    echo "  icon not found   $name  ($icon.png is not in dashboard-icons)"; skipped=$((skipped + 1)); continue
  fi
  if [[ $MODE != --apply ]]; then echo "  would get        $name  <- $icon.png ($(wc -c < "$TMP/$icon.png" | tr -d ' ') bytes)"; continue; fi
  if out=$(curl -sS --fail-with-body -m 30 -X POST -H "X-API-KEY: $KEY" -F "file=@$TMP/$icon.png;type=image/png" "$ISSUER/api/oidc/clients/$id/logo" 2>&1); then
    echo "  logo set         $name  <- $icon.png"; done=$((done + 1))
  else
    echo "  FAILED           $name: $(head -c 300 <<<"$out")"; exit 1
  fi
done <<<"$clients"

if [[ $MODE == --apply ]]; then echo "$done logos set, $skipped clients left alone."
else echo "Nothing was changed. To upload: scripts/pocket-id-logos.sh --apply"; fi
