#!/usr/bin/env bash
# gitea-registry-logins.sh: the read-only logins the two image pulls from Gitea's registry use, so
# Gitea can refuse strangers (#798, H1). Run on the Mac, from anywhere in the repo.
#
#   runner   apps/docker/gitea-runner/docker-config.json.sops   CI job images (the runner VM)
#   setbook  apps/kubernetes/talos/apps/setbook/gitea-registry.sops.yaml   imagePullSecret (Talos)
#   liftr    apps/kubernetes/talos/apps/liftr/gitea-registry.sops.yaml     imagePullSecret (Talos)
#
#   scripts/gitea-registry-logins.sh [runner|setbook|liftr]      (no argument: runner and setbook)
#
# Each gets its own token, made by Gitea's command line on Athena with the scope read:package (it can
# pull images, nothing else), and it goes straight into sops: never printed, never an argument. Then
# commit the files. To rotate: run this again, merge, run the Semaphore template gitea-runner, and
# delete the older registry-* tokens in Gitea (Settings, Applications).
# Needs ssh to Athena (SSH_KEY, default ~/.ssh/homelab-mac_id_ed25519), sops and python3.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
REGISTRY=gitea.hughboi.cc
command -v sops >/dev/null || { echo "sops not found"; exit 1; }

token() {  # token <client>
  local name t
  name=registry-$1-$(date +%Y-%m-%d-%H%M)
  t=$(ssh -i "$KEY" -o BatchMode=yes hughboi@10.10.10.8 \
    "sudo docker exec -u git gitea gitea admin user generate-access-token --username hughboi --token-name $name --scopes read:package --raw" | tail -1 | tr -d '\r\n')
  [[ $t =~ ^[0-9a-f]{40}$ ]] || { echo "Gitea did not answer with a token" >&2; return 1; }
  printf '%s' "$t"
}
docker_config() {  # stdin: the token; stdout: a Docker config.json with that login
  python3 -c 'import base64,json,sys; t=sys.stdin.read(); print(json.dumps({"auths":{sys.argv[1]:{"auth":base64.b64encode(("hughboi:"+t).encode()).decode()}}}))' "$REGISTRY"
}
store() {  # store <file> <input type> <output type>; stdin: the plain text
  trap 'rm -f "$1.new"' RETURN
  sops --encrypt --input-type "$2" --output-type "$3" --filename-override "$PWD/$1" /dev/stdin > "$1.new"
  mv "$1.new" "$1"
  echo "wrote $1 (encrypted)"
}
runner() { token runner | docker_config | store apps/docker/gitea-runner/docker-config.json.sops json json; }
setbook() {
  token setbook | docker_config | python3 -c '
import base64,sys
print("apiVersion: v1\nkind: Secret\ntype: kubernetes.io/dockerconfigjson\nmetadata:\n  name: gitea-registry\n  namespace: setbook\ndata:\n  .dockerconfigjson: "+base64.b64encode(sys.stdin.read().strip().encode()).decode())' \
    | store apps/kubernetes/talos/apps/setbook/gitea-registry.sops.yaml yaml yaml
}
liftr() {
  token liftr | docker_config | python3 -c '
import base64,sys
print("apiVersion: v1\nkind: Secret\ntype: kubernetes.io/dockerconfigjson\nmetadata:\n  name: gitea-registry\n  namespace: liftr\ndata:\n  .dockerconfigjson: "+base64.b64encode(sys.stdin.read().strip().encode()).decode())' \
    | store apps/kubernetes/talos/apps/liftr/gitea-registry.sops.yaml yaml yaml
}
case ${1:-both} in
  runner) runner ;;
  setbook) setbook ;;
  liftr) liftr ;;
  both) runner; setbook ;;
  *) echo "usage: scripts/gitea-registry-logins.sh [runner|setbook|liftr]"; exit 2 ;;
esac
