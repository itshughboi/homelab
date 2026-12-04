#!/usr/bin/env bash
# Break-glass: apply app folders directly (normally Argo CD does this from git).
#   apps.sh                 # every app
#   apps.sh mealie ntfy     # just these
#   apps.sh --off immich    # scale an app's workloads to 0 (keeps its volumes)
# Needs kustomize + ksops on PATH and an age key that can decrypt the *.sops.yaml files.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
kubectl get --raw /readyz >/dev/null || { echo "no cluster - source talos/lab/env.sh first"; exit 1; }

if [[ ${1:-} == --off ]]; then
  shift
  for a in "$@"; do kubectl -n "$a" scale deploy,statefulset --all --replicas=0; done
  exit 0
fi

apps=("$@")
[[ ${#apps[@]} -gt 0 ]] || while IFS= read -r a; do apps+=("$a"); done < <(cd "$HERE/apps" && ls -d -- */ | tr -d /)
for a in "${apps[@]}"; do
  echo ">>> $a"
  kustomize build --enable-alpha-plugins --enable-exec --load-restrictor LoadRestrictionsNone "$HERE/apps/$a" |
    kubectl apply -f - 2>&1 | grep -v -E ' unchanged$|would violate PodSecurity "restricted' || true
done
