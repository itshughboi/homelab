#!/usr/bin/env bash
# pocket-id-client.sh <service> "<client name>" <callback URL> ID_KEY SECRET_KEY [PROMPT_KEY...]
#
# Create (or reuse) a Pocket ID OIDC client for a Docker service and write its ID and secret
# straight into apps/docker/<service>/.env.sops. Nothing secret is printed or written to disk in
# plaintext. Same approach as apps/kubernetes/talos/sso-clients.sh, for the Docker side.
#
#   scripts/pocket-id-client.sh filebrowser-quantum "FileBrowser Quantum" \
#     https://files.hughboi.cc/api/auth/oidc/callback \
#     FILEBROWSER_OIDC_CLIENT_ID FILEBROWSER_OIDC_CLIENT_SECRET FILEBROWSER_ADMIN_PASSWORD
#
# ID_KEY / SECRET_KEY: the variable names the service reads. PROMPT_KEYs: further secrets for the
# same file that you type (hidden), e.g. a local admin password. The client is limited to the
# Pocket ID group "admin" (GROUP=<name> to change, GROUP= for no restriction). PKCE=true if the app
# sends PKCE (Pocket ID then requires it).
#
# Only for a service that has no .env.sops yet (encrypting needs no private key; changing an
# existing file means decrypting it, which only Athena can: `sops apps/docker/<service>/.env.sops`).
# A service that already has one: OUT=<path inside the service dir> writes a separate file instead,
# e.g. OUT=grafana/oidc.env.sops (sops-deploy decrypts it to grafana/oidc.env; the compose file
# reads it with env_file).
#   OUT=grafana/oidc.env.sops PKCE=true scripts/pocket-id-client.sh promgraftail "Grafana (dock-prod)" \
#     https://grafana.hughboi.cc/login/generic_oauth GF_AUTH_GENERIC_OAUTH_CLIENT_ID GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET
# Needs: a Pocket ID API key (Pocket ID -> Settings -> API Keys) in the macOS keychain (service
# pocket-id-api) or POCKET_ID_API_KEY in the environment; sops. Then commit the .env.sops file.
set -euo pipefail
svc=${1:?usage: pocket-id-client.sh <service> "<client name>" <callback URL> ID_KEY SECRET_KEY [PROMPT_KEY...]}
name=${2:?client name}; cb=${3:?callback URL}; id_key=${4:?ID_KEY}; secret_key=${5:?SECRET_KEY}; shift 5
cd "$(git rev-parse --show-toplevel)"
rel="apps/docker/$svc/${OUT:-.env.sops}"
[ -d "apps/docker/$svc" ] || { echo "no apps/docker/$svc"; exit 1; }
[ ! -e "$rel" ] || { echo "$rel already exists: edit it on Athena (sops $rel)"; exit 1; }
ISSUER=https://pocket.hughboi.cc
GROUP=${GROUP-admin}
PKCE=${PKCE:-false}

KEY=${POCKET_ID_API_KEY:-$(security find-generic-password -s pocket-id-api -w 2>/dev/null || true)}
[[ -n $KEY ]] || { read -rsp "Pocket ID API key: " KEY; echo; }
api() {  # api METHOD PATH [JSON]
  local a=(-sS --fail-with-body -m 20 -X "$1" -H "X-API-KEY: $KEY" -H "Content-Type: application/json")
  [[ -n ${3:-} ]] && a+=(--data "$3")
  curl "${a[@]}" "$ISSUER/api$2"
}

# typed secrets first, so a typo there doesn't leave a half-made client behind
body=""
for k in "$@"; do
  read -rsp "$k: " v; echo
  [ -n "$v" ] || { echo "empty value for $k"; exit 1; }
  body+="$k=$v"$'\n'
done
unset v

id=$(api GET "/oidc/clients?pagination%5Blimit%5D=100" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d) if isinstance(d, dict) else d
print(next((c["id"] for c in items if c["name"] == sys.argv[1]), ""))' "$name")
if [[ -z $id ]]; then
  id=$(api POST /oidc/clients "$(python3 -c '
import json, sys
print(json.dumps({"name": sys.argv[1], "callbackURLs": [sys.argv[2]], "logoutCallbackURLs": [],
                  "isPublic": False, "pkceEnabled": sys.argv[3] == "true"}))' "$name" "$cb" "$PKCE")" \
    | python3 -c 'import json, sys; print(json.load(sys.stdin)["id"])')
  [[ -n $id ]] || { echo "could not create the client"; exit 1; }
  if [[ -n $GROUP ]]; then
    gid=$(api GET "/user-groups" | python3 -c '
import json, sys
d = json.load(sys.stdin); items = d.get("data", d) if isinstance(d, dict) else d
print(next(g["id"] for g in items if g["name"] == sys.argv[1]))' "$GROUP")
    api PUT "/oidc/clients/$id/allowed-user-groups" "{\"userGroupIds\": [\"$gid\"]}" >/dev/null
  fi
  echo "client \"$name\" created${GROUP:+ (group $GROUP only)}"
else
  echo "client \"$name\" exists: giving it a new secret"
fi
secret=$(api POST "/oidc/clients/$id/secret" | python3 -c 'import json, sys; print(json.load(sys.stdin)["secret"])')
[[ ${#secret} -ge 16 ]] || { echo "no client secret returned"; exit 1; }
body="$id_key=$id"$'\n'"$secret_key=$secret"$'\n'"$body"
unset secret KEY

# to a temp file first: a failed sops must not leave an empty .env.sops behind
printf '%s' "$body" | sops --encrypt --input-type dotenv --output-type dotenv --filename-override "$rel" /dev/stdin > "$rel.new"
unset body
[ -s "$rel.new" ] || { rm -f "$rel.new"; echo "encryption failed"; exit 1; }
mv "$rel.new" "$rel"
echo "wrote $rel (keys: $(grep -oE '^[A-Za-z_][A-Za-z0-9_]*' "$rel" | grep -v '^sops' | tr '\n' ' ')) - commit it"
