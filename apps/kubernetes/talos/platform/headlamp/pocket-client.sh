#!/usr/bin/env bash
# pocket-client.sh: the Pocket ID side of Kubernetes logins, so nothing is clicked in Pocket ID.
# Each step only if it is still missing:
#   1. two OIDC clients, both usable only by the group "admin":
#        "Talos Headlamp"  confidential, callback https://headlamp.hughboi.cc/oidc-callback
#      (an existing client gets its callbacks set to these on every run, so a rename is one run)
#        "Talos kubectl"   public with PKCE (no secret on the Mac), callbacks on localhost for kubelogin
#   2. their client IDs in talos/lab/patches/controlplane.yaml (KubeAuthenticationConfig audiences:
#      the API server trusts tokens made for either)
#   3. Headlamp's client secret, straight from Pocket ID into platform/headlamp-oidc.sops.yaml
#      (the Secret Headlamp reads). Never printed or on disk in plain text.
#
#   apps/kubernetes/talos/platform/headlamp/pocket-client.sh             (from the repo, on the Mac)
#   ROTATE=1 apps/kubernetes/talos/platform/headlamp/pocket-client.sh    new Headlamp secret (then commit, merge)
#
# The Pocket ID API key: pocket_id_api_key in ansible/playbooks/proxmox/baseline-secrets.sops.yaml
# (the same one ansible/playbooks/backup/pbs-sso uses). Needs: curl, jq, sops, kubectl.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO=$(cd "$HERE/../../../../.." && pwd)
POCKET=https://pocket.hughboi.cc
GROUP="admin"
HEADLAMP_CALLBACK=https://headlamp.hughboi.cc/oidc-callback
PATCH="$REPO/talos/lab/patches/controlplane.yaml"
SECRET_FILE="$REPO/apps/kubernetes/talos/platform/headlamp-oidc.sops.yaml"
for bin in curl jq sops kubectl; do command -v "$bin" >/dev/null || { echo "$bin not found"; exit 1; }; done

key=$(sops -d --extract '["pocket_id_api_key"]' "$REPO/ansible/playbooks/proxmox/baseline-secrets.sops.yaml")
api() {  # method path [json body]: the key goes in a header read from a file descriptor, not argv
  curl -fsS -X "$1" -H @<(printf 'X-API-KEY: %s\nContent-Type: application/json\n' "$key") \
    ${3:+--data "$3"} "$POCKET/api/$2"
}
items() { jq -c 'if type == "object" then .data else . end'; }

group_id=$(api GET user-groups | items | jq -r --arg g "$GROUP" '.[] | select(.name == $g) | .id')
[[ -n $group_id ]] || { echo "no group \"$GROUP\" in Pocket ID"; exit 1; }
clients=$(api GET 'oidc/clients?pagination%5Blimit%5D=100' | items)

client() {  # name callbacks-json public -> prints the client's ID (made if missing, limited to the group)
  local name=$1 cb=$2 public=$3 id
  id=$(jq -r --arg n "$name" '.[] | select(.name == $n) | .id' <<<"$clients")
  if [[ -z $id ]]; then
    id=$(api POST oidc/clients "$(jq -cn --arg n "$name" --argjson cb "$cb" --argjson p "$public" \
      '{name: $n, callbackURLs: $cb, logoutCallbackURLs: [], isPublic: $p, pkceEnabled: $p}')" | jq -r .id)
    echo "created the Pocket ID client \"$name\"" >&2
  else
    api PUT "oidc/clients/$id" "$(jq -cn --arg n "$name" --argjson cb "$cb" --argjson p "$public" \
      '{name: $n, callbackURLs: $cb, logoutCallbackURLs: [], isPublic: $p, pkceEnabled: $p}')" >/dev/null
    echo "the Pocket ID client \"$name\" is there (callbacks set)" >&2
  fi
  api PUT "oidc/clients/$id/allowed-user-groups" "$(jq -cn --arg g "$group_id" '{userGroupIds: [$g]}')" >/dev/null
  printf '%s' "$id"
}
headlamp_id=$(client "Talos Headlamp" "[\"$HEADLAMP_CALLBACK\"]" false)
kubectl_id=$(client "Talos kubectl" '["http://localhost:8000","http://localhost:18000"]' true)
echo "only the group \"$GROUP\" may use them"

for pair in "POCKET_HEADLAMP_CLIENT_ID:$headlamp_id:Talos Headlamp" "POCKET_KUBECTL_CLIENT_ID:$kubectl_id:Talos kubectl"; do
  IFS=: read -r placeholder id label <<<"$pair"
  if grep -q -- "- $placeholder" "$PATCH"; then
    sed -i.bak "s/- $placeholder/- $id/" "$PATCH" && rm -f "$PATCH.bak"
    echo "wrote the $label client ID into talos/lab/patches/controlplane.yaml"
  elif ! grep -q -- "- $id  # $label" "$PATCH"; then
    echo "WARNING: talos/lab/patches/controlplane.yaml doesn't list $id ($label) as an audience: check it"
  fi
done

if [[ -f $SECRET_FILE && -z ${ROTATE:-} ]]; then
  echo "platform/headlamp-oidc.sops.yaml is there (ROTATE=1 for a new secret)"
else
  api POST "oidc/clients/$headlamp_id/secret" | jq -r '.secret' |
    { read -r s
      printf 'OIDC_CLIENT_ID=%s\nOIDC_CLIENT_SECRET=%s\nOIDC_ISSUER_URL=%s\nOIDC_SCOPES=%s\nOIDC_CALLBACK_URL=%s\n' \
        "$headlamp_id" "$s" "$POCKET" "profile,email,groups" "$HEADLAMP_CALLBACK" |
        kubectl create secret generic headlamp-oidc -n headlamp --from-env-file=/dev/stdin --dry-run=client -o yaml; } |
    sops -e --input-type yaml --output-type yaml \
      --filename-override apps/kubernetes/talos/platform/headlamp-oidc.sops.yaml /dev/stdin > "$SECRET_FILE.tmp"
  mv "$SECRET_FILE.tmp" "$SECRET_FILE"
  ks="$REPO/apps/kubernetes/talos/platform/ksops.yaml"
  grep -q 'headlamp-oidc.sops.yaml' "$ks" || printf '  - ./headlamp-oidc.sops.yaml\n' >> "$ks"
  echo "wrote platform/headlamp-oidc.sops.yaml with a fresh secret (listed in platform/ksops.yaml)"
fi
unset key
echo "next: commit talos/lab/patches/controlplane.yaml and apps/kubernetes/talos/platform/ (docs/9-talos/15-SSO.md)"
