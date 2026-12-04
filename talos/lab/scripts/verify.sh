#!/usr/bin/env bash
# End-to-end check of the Talos cluster and everything around it. Read-only except for short-lived
# test pods/namespaces it creates and deletes. Run after any build, rebuild or network change.
#   source talos/lab/env.sh && talos/lab/scripts/verify.sh
# Exit code = number of failed checks.
set -uo pipefail
source "$(dirname "$0")/../env.sh" >/dev/null
SSH=(ssh -n -o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes -i ~/.ssh/homelab-mac_id_ed25519)
fail=0
ok()  { printf '  ok    %s\n' "$*"; }
bad() { printf '  FAIL  %s\n' "$*"; fail=$((fail+1)); }
check() { local d=$1; shift; if "$@" >/dev/null 2>&1; then ok "$d"; else bad "$d"; fi; }

echo "== Cluster"
n=$(kubectl get nodes --no-headers 2>/dev/null | awk '$2=="Ready"' | wc -l | xargs)
[[ $n -eq $(nodes | wc -l | xargs) ]] && ok "nodes Ready: $n" || bad "nodes Ready: $n"
c=$(kubectl -n kube-system get ds cilium -o jsonpath='{.status.numberReady}/{.status.desiredNumberScheduled}')
[[ ${c%/*} == "${c#*/}" ]] && ok "cilium $c" || bad "cilium $c"
e=$(talosctl -n "$(cp_ips | head -1)" etcd members 2>/dev/null | tail -n +2 | wc -l | xargs)
[[ $e -eq $(cp_ips | wc -l | xargs) ]] && ok "etcd members: $e" || bad "etcd members: $e"
check "talosctl health" talosctl -n "$(cp_ips | head -1)" health --wait-timeout 2m
u=$(kubectl -n argocd get applications --no-headers 2>/dev/null | awk '$3!="Healthy"{print $1}' | xargs)
[[ -z $u ]] && ok "Argo CD: every application Healthy" || bad "Argo CD not Healthy: $u"
p=$(kubectl get pods -A --no-headers 2>/dev/null | awk '$4!="Running" && $4!="Completed"{print $1"/"$2"("$4")"}' | xargs)
[[ -z $p ]] && ok "every pod Running/Completed" || bad "pods: $p"

echo "== Apps (from here, like a browser)"
for h in home argocd grafana adguard bookkeeping fastenhealth file freshrss home-assistant mealie \
         ntfy pocket romm search semaphore syncthing hoarder paperless yt; do
  c=$(curl -sk -m 15 -L -o /dev/null -w '%{http_code}' "https://$h.talos.hughboi.cc/")
  [[ $c =~ ^(200|302)$ ]] && ok "$h.talos ($c)" || bad "$h.talos ($c)"
done

echo "== SSO (login hands off to Pocket ID)"
sso() { curl -sk -m 10 -o /dev/null -w '%{redirect_url}' "$2" | grep -q 'pocket.hughboi.cc/authorize' && ok "$1" || bad "$1"; }
sso "argocd"   "https://argocd.talos.hughboi.cc/auth/login?return_url=https%3A%2F%2Fargocd.talos.hughboi.cc%2F"
sso "grafana"  "https://grafana.talos.hughboi.cc/login/generic_oauth"
for h in prometheus longhorn headlamp hubble; do sso "$h (oauth2-proxy)" "https://$h.talos.hughboi.cc/"; done

echo "== Cluster -> outside (firewall, from a pod)"
kubectl run verify-net --image=curlimages/curl:8.17.0 --restart=Never --rm -i --quiet --command -- sh -c 'sleep 3   # kubectl run -i attaches late: without this the first lines are lost
  t(){ c=$(curl -sk -m 6 -o /dev/null -w "%{http_code}" "$2"); [ "$c" != 000 ] && echo "  ok    $1 ($c)" || echo "  FAIL  $1"; }
  t "Pocket ID (dock-prod 443)" https://pocket.hughboi.cc/.well-known/openid-configuration
  t "ntfy (dock-prod 443)"      https://ntfy.hughboi.cc/v1/health
  t "Gitea (Athena 3000)"       http://10.10.10.8:3000/api/healthz
  t "internet"                  https://ghcr.io/' 2>/dev/null | tee /tmp/verify-net.$$
fail=$((fail + $(grep -c FAIL /tmp/verify-net.$$))); rm -f /tmp/verify-net.$$

echo "== Management -> cluster"
for h in 10.10.10.1 10.10.10.2; do
  check "$h ping ${VIP%.*}.62"       "${SSH[@]}" root@$h "ping -c2 -W2 ${VIP%.*}.62"
  check "$h node-exporter :9100"   "${SSH[@]}" root@$h "curl -sf -m5 -o /dev/null http://${VIP%.*}.62:9100/metrics"
done
up=$("${SSH[@]}" hughboi@10.10.10.10 'docker exec prometheus wget -qO- "http://localhost:9090/api/v1/query?query=probe_success" 2>/dev/null' |
  python3 -c 'import json,sys; r=[x for x in json.load(sys.stdin)["data"]["result"] if x["metric"].get("group","").startswith("Talos")]; print(sum(x["value"][1]=="1" for x in r), len(r))' 2>/dev/null)
[[ -n $up && ${up% *} == "${up#* }" ]] && ok "central uptime checks for Talos: ${up% *}/${up#* } up" || bad "central uptime checks for Talos: ${up:-no data}"

echo "== Traefik sees real client IPs; Argo CD webhook only from Gitea"
me=$(curl -sk -m 8 -H 'Host: argocd.talos.hughboi.cc' -X POST -o /dev/null -w '%{http_code}' https://argocd.talos.hughboi.cc/api/webhook)
[[ $me == 403 ]] && ok "webhook refused from here (403)" || bad "webhook from here: $me (want 403)"
ga=$("${SSH[@]}" hughboi@10.10.10.8 "curl -sk -m 8 -X POST -o /dev/null -w '%{http_code}' https://argocd.talos.hughboi.cc/api/webhook")
[[ $ga != 403 && $ga != 000 ]] && ok "webhook reaches Argo CD from Gitea ($ga)" || bad "webhook from Gitea: $ga"

echo; [[ $fail -eq 0 ]] && echo "ALL CHECKS PASSED" || echo "$fail CHECK(S) FAILED"
exit $fail
