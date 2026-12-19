#!/usr/bin/env bash
# SSO for the Talos cluster: create (or reuse) the Pocket ID OIDC clients and write their secrets
# straight into SOPS files. Nothing secret is printed or written to disk in plaintext.
#
#   apps/kubernetes/talos/sso-clients.sh            create missing clients + their SOPS files
#   apps/kubernetes/talos/sso-clients.sh --rotate   also give existing clients a new secret
#
# Clients (Pocket ID → Admin → OIDC Clients), each limited to the Pocket ID group "admin":
#   Talos Argo CD      → platform/argocd-oidc.sops.yaml   (Secret argocd-oidc, ns argocd)
#   Talos oauth2-proxy → platform/oauth2-proxy.sops.yaml  (Secret oauth2-proxy, ns oauth2-proxy;
#                        the login gate for Longhorn, Hubble, Prometheus, Headlamp, AdGuard)
# Every run also sets each existing client's callback addresses to the ones below.
#   Karakeep           → apps/hoarder/hoarder-oidc.sops.yaml (Secret hoarder-oidc, ns hoarder)
#   Mealie             → apps/mealie/mealie-oidc.sops.yaml   (Secret mealie-oidc, ns mealie)
#
# Needs: a Pocket ID API key (Pocket ID → Settings → API Keys) in the macOS keychain
# (service pocket-id-api) or POCKET_ID_API_KEY in the environment; sops + an age key for the repo.
# Then commit the .sops.yaml files it wrote; Argo CD applies them.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../.." && pwd)"
ISSUER=https://pocket.hughboi.cc
GROUP="admin"
ROTATE=${1:-}

KEY=${POCKET_ID_API_KEY:-$(security find-generic-password -s pocket-id-api -w 2>/dev/null || true)}
[[ -n $KEY ]] || { read -rsp "Pocket ID API key: " KEY; echo; }
api() {  # api METHOD PATH [JSON]
  local a=(-sS --fail-with-body -m 20 -X "$1" -H "X-API-KEY: $KEY" -H "Content-Type: application/json")
  [[ -n ${3:-} ]] && a+=(--data "$3")
  curl "${a[@]}" "$ISSUER/api$2"
}

GROUP_ID=$(api GET "/user-groups" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d) if isinstance(d, dict) else d
print(next(g["id"] for g in items if g["name"] == sys.argv[1]))' "$GROUP")

# client NAME CALLBACK LOGOUT_CALLBACK PKCE(true|false) -> prints "id new|existing"
# PKCE on = Pocket ID *requires* it: only for apps that send it (Grafana use_pkce, oauth2-proxy S256).
client() {
  local name=$1 cb=$2 logout=$3 pkce=$4 id
  id=$(api GET "/oidc/clients?pagination%5Blimit%5D=100" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d) if isinstance(d, dict) else d
print(next((c["id"] for c in items if c["name"] == sys.argv[1]), ""))' "$name")
  if [[ -z $id ]]; then
    id=$(api POST /oidc/clients "$(python3 -c '
import json, sys
print(json.dumps({"name": sys.argv[1], "callbackURLs": [sys.argv[2]],
                  "logoutCallbackURLs": [sys.argv[3]] if sys.argv[3] else [],
                  "isPublic": False, "pkceEnabled": sys.argv[4] == "true"}))' "$name" "$cb" "$logout" "$pkce")" \
      | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')
    api PUT "/oidc/clients/$id/allowed-user-groups" "{\"userGroupIds\": [\"$GROUP_ID\"]}" >/dev/null
    echo "$id new"
  else
    # Keep an existing client's addresses as written here (a renamed host is then one run).
    api PUT "/oidc/clients/$id" "$(python3 -c '
import json, sys
print(json.dumps({"name": sys.argv[1], "callbackURLs": [sys.argv[2]],
                  "logoutCallbackURLs": [sys.argv[3]] if sys.argv[3] else [],
                  "isPublic": False, "pkceEnabled": sys.argv[4] == "true"}))' "$name" "$cb" "$logout" "$pkce")" >/dev/null
    echo "$id existing"
  fi
}

# write_secret FILE NAMESPACE NAME LABELS_JSON then KEY=ENV_VAR pairs (values read from the env)
write_secret() {
  local rel=$1 ns=$2 name=$3 labels=$4; shift 4
  python3 - "$ns" "$name" "$labels" "$@" <<'PY' | (cd "$REPO" && sops --encrypt --input-type yaml --output-type yaml \
      --filename-override "$rel" /dev/stdin > "$REPO/$rel.new") && mv "$REPO/$rel.new" "$REPO/$rel"
import json, os, sys, yaml
ns, name, labels, *pairs = sys.argv[1:]
meta = {"name": name, "namespace": ns}
if json.loads(labels): meta["labels"] = json.loads(labels)
data = {k: os.environ[v] for k, v in (p.split("=", 1) for p in pairs)}
print(yaml.safe_dump({"apiVersion": "v1", "kind": "Secret", "metadata": meta, "type": "Opaque", "stringData": data},
                     sort_keys=False))
PY
  echo "  wrote $rel"
}

P=apps/kubernetes/talos/platform
make() {  # make NAME CALLBACK LOGOUT PKCE FILE NS SECRET LABELS KEYMAP...
  local name=$1 cb=$2 logout=$3 pkce=$4 file=$5 ns=$6 sname=$7 labels=$8 id state; shift 8
  read -r id state < <(client "$name" "$cb" "$logout" "$pkce")
  [[ -n $id ]] || { echo "$name: could not create/find the client"; exit 1; }
  if [[ $state == existing && $ROTATE != --rotate && -f "$REPO/$file" ]]; then
    echo "$name: exists, $file exists - skipped (--rotate for a new secret)"; return
  fi
  CLIENT_ID=$id
  CLIENT_SECRET=$(api POST "/oidc/clients/$id/secret" | python3 -c 'import json, sys; print(json.load(sys.stdin)["secret"])')
  COOKIE_SECRET=$(python3 -c 'import base64, os; print(base64.urlsafe_b64encode(os.urandom(32)).decode())')
  [[ ${#CLIENT_SECRET} -ge 16 ]] || { echo "$name: no client secret returned"; exit 1; }
  export CLIENT_ID CLIENT_SECRET COOKIE_SECRET
  write_secret "$file" "$ns" "$sname" "$labels" "$@"
  unset CLIENT_SECRET COOKIE_SECRET
  echo "$name: $state client, secret stored"
}

make "Talos Argo CD" https://argo.hughboi.cc/auth/callback https://argo.hughboi.cc/login false \
  $P/argocd-oidc.sops.yaml argocd argocd-oidc '{"app.kubernetes.io/part-of": "argocd"}' \
  client-id=CLIENT_ID client-secret=CLIENT_SECRET
# "Talos Grafana" is no longer made here: the cluster's Grafana was retired on 2026-12-16 (its Pocket ID
# client can be deleted in Pocket ID; platform/grafana-oidc.sops.yaml is unused).
make "Talos oauth2-proxy" https://auth.talos.hughboi.cc/oauth2/callback "" true \
  $P/oauth2-proxy.sops.yaml oauth2-proxy oauth2-proxy '{}' \
  client-id=CLIENT_ID client-secret=CLIENT_SECRET cookie-secret=COOKIE_SECRET
# Apps with a sign-in of their own. Each Secret holds only the two client values; the app's
# deployment reads it after its main Secret (envFrom order), so these win over older values there.
A=apps/kubernetes/talos/apps
make "Karakeep" https://hoarder.hughboi.cc/api/auth/callback/custom "" false \
  $A/hoarder/hoarder-oidc.sops.yaml hoarder hoarder-oidc '{}' \
  OAUTH_CLIENT_ID=CLIENT_ID OAUTH_CLIENT_SECRET=CLIENT_SECRET
make "Mealie" https://mealie.hughboi.cc/login "" false \
  $A/mealie/mealie-oidc.sops.yaml mealie mealie-oidc '{}' \
  OIDC_CLIENT_ID=CLIENT_ID OIDC_CLIENT_SECRET=CLIENT_SECRET
echo "Done. Commit $P/{argocd-oidc,grafana-oidc,oauth2-proxy}.sops.yaml, $A/hoarder/hoarder-oidc.sops.yaml and $A/mealie/mealie-oidc.sops.yaml"
