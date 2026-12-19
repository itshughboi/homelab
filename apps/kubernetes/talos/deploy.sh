#!/usr/bin/env bash
# Bootstrap GitOps on the Talos cluster: Argo CD (+ KSOPS), the two bootstrap secrets, and the
# root Application. Argo CD then syncs everything in argocd/apps/ from git (platform + apps).
#
#   source talos/lab/env.sh && apps/kubernetes/talos/deploy.sh
#
# Break-glass (Argo CD down/broken): apply the platform + apps straight from this checkout:
#   apps/kubernetes/talos/deploy.sh --direct
#
# Needs: helm, kustomize, ksops, sops on PATH and an age key that can decrypt the *.sops.yaml
# files (yours: ~/Library/Application Support/sops/age/keys.txt).
set -euo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
P="$HERE/platform"

# Chart versions live in ONE place: the Argo CD Applications (argocd/apps/<name>.yaml, the chart
# is their first source, so the first targetRevision). Renovate bumps them there; break-glass uses
# exactly what Argo CD would.
chart_version() { awk '/targetRevision:/ {print $2; exit}' "$HERE/argocd/apps/$1.yaml"; }
LONGHORN_VERSION=$(chart_version longhorn)
CERT_MANAGER_VERSION=$(chart_version cert-manager)
EXTERNAL_DNS_VERSION=$(chart_version external-dns)
TRAEFIK_VERSION=$(chart_version traefik)
ARGOCD_VERSION=$(chart_version argocd)
KPS_VERSION=$(chart_version kube-prometheus-stack)
DESCHEDULER_VERSION=$(chart_version descheduler)
HEADLAMP_VERSION=$(chart_version headlamp)
ALLOY_VERSION=$(chart_version alloy)
BLACKBOX_VERSION=$(chart_version blackbox)
OAUTH2_PROXY_VERSION=$(chart_version oauth2-proxy)

kubectl get --raw /readyz >/dev/null || { echo "no cluster - source talos/lab/env.sh first"; exit 1; }
for bin in helm kustomize ksops sops; do command -v $bin >/dev/null || { echo "$bin not on PATH"; exit 1; }; done
step() { printf '\n>>> %s\n' "$*"; }
ns() {   # ns <name> [pod-security level]  (create-if-missing; never strips labels)
  kubectl get namespace "$1" >/dev/null 2>&1 || kubectl create namespace "$1" >/dev/null
  [[ -n ${2:-} ]] && kubectl label namespace "$1" --overwrite "pod-security.kubernetes.io/enforce=$2" >/dev/null
  return 0
}
helm_repo() { helm repo add "$1" "$2" >/dev/null 2>&1 || true; }

step "Argo CD $ARGOCD_VERSION (+ KSOPS) and bootstrap secrets"
helm_repo argo https://argoproj.github.io/argo-helm
helm repo update argo >/dev/null
ns argocd
sops -d "$HERE/bootstrap/sops-age.sops.yaml" | kubectl apply -f - >/dev/null      # cluster age key
if [[ -f "$HERE/bootstrap/homelab-repo.sops.yaml" ]]; then
  sops -d "$HERE/bootstrap/homelab-repo.sops.yaml" | kubectl apply -f - >/dev/null # repo credential
else
  echo "!!! No Argo CD repo credential yet - create it once (Gitea token, repository: Read only):"
  echo "    apps/kubernetes/talos/secret.sh argocd-repo   # then commit bootstrap/homelab-repo.sops.yaml"
  exit 1
fi
helm upgrade --install argocd argo/argo-cd -n argocd --version "$ARGOCD_VERSION" \
  -f "$P/argocd/values.yaml" --wait --timeout 10m

if [[ ${1:-} != --direct ]]; then
  step "Root Application - Argo CD takes it from here"
  # The projects first: the root app belongs to "talos" (not "default", audit S-09), which must
  # exist before it can sync. Argo CD manages the file from then on (apps/project.yaml).
  kubectl apply -f "$HERE/argocd/apps/project.yaml"
  kubectl apply -f "$HERE/argocd/root.yaml"
  echo "Watch: kubectl -n argocd get applications   (or https://argo.hughboi.cc)"
  echo "Admin password: kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d"
  exit 0
fi

# ---------------------------------------------------------------- break-glass: --direct
helm_repo longhorn https://charts.longhorn.io
helm_repo jetstack https://charts.jetstack.io
helm_repo external-dns https://kubernetes-sigs.github.io/external-dns/
helm_repo traefik https://traefik.github.io/charts
helm_repo prometheus-community https://prometheus-community.github.io/helm-charts
helm_repo descheduler https://kubernetes-sigs.github.io/descheduler/
helm_repo headlamp https://kubernetes-sigs.github.io/headlamp/
helm_repo grafana https://grafana.github.io/helm-charts
helm_repo oauth2-proxy https://oauth2-proxy.github.io/manifests
helm repo update longhorn jetstack external-dns traefik prometheus-community descheduler headlamp grafana oauth2-proxy >/dev/null

step "Longhorn $LONGHORN_VERSION"
ns longhorn-system privileged
helm upgrade --install longhorn longhorn/longhorn -n longhorn-system \
  --version "$LONGHORN_VERSION" -f "$P/longhorn/values.yaml" --wait --timeout 10m

step "cert-manager $CERT_MANAGER_VERSION"
ns cert-manager
helm upgrade --install cert-manager jetstack/cert-manager -n cert-manager \
  --version "$CERT_MANAGER_VERSION" -f "$P/cert-manager/values.yaml" --wait

step "kube-prometheus-stack $KPS_VERSION (CRDs needed by the platform config and apps)"
ns monitoring privileged
helm upgrade --install kube-prometheus-stack prometheus-community/kube-prometheus-stack -n monitoring \
  --version "$KPS_VERSION" -f "$P/monitoring/values.yaml" --wait --timeout 15m

step "Platform config (issuers, wildcard cert, routes, encrypted secrets)"
for n in external-dns traefik headlamp; do ns $n; done
kustomize build --enable-alpha-plugins --enable-exec --load-restrictor LoadRestrictionsNone "$P" | kubectl apply -f - >/dev/null

step "ExternalDNS $EXTERNAL_DNS_VERSION, Traefik $TRAEFIK_VERSION, descheduler, Headlamp"
helm upgrade --install external-dns external-dns/external-dns -n external-dns \
  --version "$EXTERNAL_DNS_VERSION" -f "$P/external-dns/values.yaml" --wait
helm upgrade --install traefik traefik/traefik -n traefik --version "$TRAEFIK_VERSION" \
  -f "$P/traefik/values.yaml" --wait
helm upgrade --install descheduler descheduler/descheduler -n kube-system \
  --version "$DESCHEDULER_VERSION" -f "$P/descheduler/values.yaml" --wait
helm upgrade --install headlamp headlamp/headlamp -n headlamp --version "$HEADLAMP_VERSION" \
  -f "$P/headlamp/values.yaml" --wait

step "oauth2-proxy $OAUTH2_PROXY_VERSION (Pocket ID login for Longhorn, Hubble, Prometheus, Headlamp)"
helm upgrade --install oauth2-proxy oauth2-proxy/oauth2-proxy -n oauth2-proxy --version "$OAUTH2_PROXY_VERSION" \
  -f "$P/oauth2-proxy/values.yaml" --wait

step "blackbox exporter $BLACKBOX_VERSION, Alloy $ALLOY_VERSION (logs go to the central Loki; the cluster's Loki is in _sunset/)"
helm upgrade --install blackbox prometheus-community/prometheus-blackbox-exporter -n monitoring \
  --version "$BLACKBOX_VERSION" -f "$P/blackbox/values.yaml" --wait
helm upgrade --install alloy grafana/alloy -n monitoring --version "$ALLOY_VERSION" \
  -f "$P/alloy/values.yaml" --wait   # config: the alloy-config ConfigMap from the platform build

step "Apps"
"$HERE/apps.sh"

step "Done"
kubectl get svc -A --field-selector spec.type=LoadBalancer
