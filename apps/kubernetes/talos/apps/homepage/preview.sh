#!/usr/bin/env bash
# Try a Homepage look without touching the real one: a throwaway pod "hp-<name>" in the homepage
# namespace with the given config folder, port-forwarded to http://localhost:<port>.
#
#   apps/kubernetes/talos/apps/homepage/preview.sh up bento candidates/a-bento 3301
#   apps/kubernetes/talos/apps/homepage/preview.sh down bento
#
# <folder> is relative to this directory. Files missing from it (services.yaml, widgets.yaml, ...)
# come from config/, so a candidate only needs its custom.css (and settings.yaml if it changes it).
# Argo CD doesn't manage these pods; "down" removes the pod and its ConfigMap.
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
REPO="$(cd "$HERE/../../../../.." && pwd)"
# Cluster access: your KUBECONFIG if set, else the lab's talos/lab/env.sh (git-ignored, so only in
# the checkout where the cluster was built).
if [[ -z ${KUBECONFIG:-} ]]; then
  # shellcheck disable=SC1091
  [[ -f "$REPO/talos/lab/env.sh" ]] && source "$REPO/talos/lab/env.sh" >/dev/null 2>&1
fi
kubectl -n homepage get deploy homepage >/dev/null 2>&1 || {
  echo "Can't reach the cluster: set KUBECONFIG or run from the checkout that has talos/lab/env.sh"; exit 1; }
act=${1:?up|down} name=hp-${2:?name}
if [[ $act == down ]]; then
  pkill -f "port-forward pod/$name " 2>/dev/null || true
  kubectl -n homepage delete pod "$name" --ignore-not-found --wait=false >/dev/null
  kubectl -n homepage delete configmap "$name-config" --ignore-not-found >/dev/null
  echo "$name removed"; exit 0
fi
src="$HERE/${3:?folder}" port=${4:?port}
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
cp "$HERE"/config/*.yaml "$HERE"/config/custom.css "$HERE"/config/custom.js "$tmp"/
for f in "$src"/*.yaml "$src"/*.css "$src"/*.js; do [[ -f $f ]] && cp "$f" "$tmp"/; done
files=(); mounts=""
for f in "$tmp"/*; do b=$(basename "$f"); files+=(--from-file="$f"); mounts+="        - {name: cfg, mountPath: /app/config/$b, subPath: $b}"$'\n'; done
kubectl -n homepage create configmap "$name-config" "${files[@]}" --dry-run=client -o yaml | kubectl apply -f - >/dev/null
kubectl -n homepage delete pod "$name" --ignore-not-found >/dev/null
IMG=$(kubectl -n homepage get deploy homepage -o jsonpath='{.spec.template.spec.containers[0].image}')
kubectl apply -f - >/dev/null <<YAML
apiVersion: v1
kind: Pod
metadata: {name: $name, namespace: homepage, labels: {purpose: preview}}
spec:
  serviceAccountName: homepage
  enableServiceLinks: false
  securityContext: {runAsNonRoot: true, runAsUser: 1000, runAsGroup: 1000, seccompProfile: {type: RuntimeDefault}}
  containers:
    - name: homepage
      image: $IMG
      envFrom: [{secretRef: {name: homepage-env}}]
      env: [{name: HOMEPAGE_ALLOWED_HOSTS, value: "localhost:$port,127.0.0.1:$port"}]
      resources: {requests: {memory: 128Mi, cpu: 50m}, limits: {memory: 384Mi}}
      securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}
      volumeMounts:
$mounts        - {name: logs, mountPath: /app/config/logs}
        - {name: next, mountPath: /app/.next/cache}
  volumes:
    - {name: cfg, configMap: {name: $name-config}}
    - {name: logs, emptyDir: {}}
    - {name: next, emptyDir: {}}
YAML
kubectl -n homepage wait --for=condition=Ready "pod/$name" --timeout=90s >/dev/null
pkill -f "port-forward pod/$name " 2>/dev/null || true
(kubectl -n homepage port-forward "pod/$name" "$port:3000" >/dev/null 2>&1 &)
for _ in 1 2 3 4 5 6; do sleep 2; curl -s -o /dev/null "http://localhost:$port/" && break; done
# Homepage serves a pre-built page; rebuild it so settings.yaml's layout applies
curl -s -o /dev/null "http://localhost:$port/api/revalidate"
echo "$name: http://localhost:$port  (remove with: $0 down ${2})"
