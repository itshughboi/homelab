#!/usr/bin/env bash
# Network audit: throughput, latency and jitter across the paths that matter, so changes (a 2.5 GbE
# switch, MTU 9000, a new host) can be compared. Creates the namespace `net-audit` (iperf3 pods
# pinned to each worker + a LoadBalancer) and deletes it at the end. Results:
# docs/1-networking/Performance-Baseline.md.
#   source talos/lab/env.sh && talos/lab/scripts/net-audit.sh
set -uo pipefail
source "$(dirname "$0")/../env.sh" >/dev/null
NS=net-audit IMG=nicolaka/netshoot:v0.14
SSH=(ssh -o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes -i ~/.ssh/homelab-mac_id_ed25519)
workers=$(nodes | awk '$2=="worker"{print $1}')
trap 'kubectl delete ns $NS --wait=false >/dev/null 2>&1' EXIT

kubectl create ns $NS >/dev/null
kubectl label ns $NS pod-security.kubernetes.io/enforce=privileged --overwrite >/dev/null
for w in $workers; do
  kubectl -n $NS run srv-$w --image=$IMG --labels=app=srv-$w --overrides="{\"spec\":{\"nodeName\":\"$w\"}}" --command -- iperf3 -s >/dev/null
  kubectl -n $NS run cli-$w --image=$IMG --overrides="{\"spec\":{\"nodeName\":\"$w\"}}" --command -- sleep 3600 >/dev/null
done
first=$(echo "$workers" | head -1)
kubectl -n $NS expose pod srv-$first --name=lb --type=LoadBalancer --port=5201 >/dev/null
kubectl -n $NS wait --for=condition=Ready pod --all --timeout=180s >/dev/null
for _ in $(seq 1 30); do LB=$(kubectl -n $NS get svc lb -o jsonpath='{.status.loadBalancer.ingress[0].ip}'); [[ -n $LB ]] && break; sleep 2; done

ip()   { kubectl -n $NS get pod "$1" -o jsonpath='{.status.podIP}'; }
host() { nodes | awk -v n="$1" '$1==n{print $6}'; }
gbps() { python3 -c 'import json,sys
try:
    d=json.load(sys.stdin)["end"]; print("%.2f Gbit/s, %s retransmits" % (d["sum_received"]["bits_per_second"]/1e9, d["sum_sent"].get("retransmits",0)))
except Exception as e: print("no result")'; }
iperf() { kubectl -n $NS exec "$1" -- iperf3 -c "$2" -t 10 -P 4 -J 2>/dev/null | gbps; }
lat()  { kubectl -n $NS exec "$1" -- ping -c 100 -i 0.05 -q "$2" 2>/dev/null | awk -F'[/ ]' '/rtt/{printf "avg %s ms, jitter %s ms", $8, $10} /packet loss/{for(i=1;i<=NF;i++) if($i ~ /%/) l=$i} END{printf ", loss %s\n", l}'; }

echo "== Throughput (iperf3, 4 streams, 10 s)"
set -- $workers
w1=$1
same=""; for a in $workers; do for b in $workers; do [[ $a != "$b" && $(host $a) == "$(host $b)" && -z $same ]] && same="$a $b"; done; done
diff=""; for a in $workers; do for b in $workers; do [[ $(host $a) != "$(host $b)" && -z $diff ]] && diff="$a $b"; done; done
[[ -n $diff ]] && { set -- $diff; echo "  pod $1 -> pod $2, different hosts:  $(iperf cli-$1 "$(ip srv-$2)")"; }
[[ -n $same ]] && { set -- $same; echo "  pod $1 -> pod $2, same host:        $(iperf cli-$1 "$(ip srv-$2)")"; }
echo "  dock-prod (pve-srv-1) -> LB $LB:  $("${SSH[@]}" hughboi@10.10.10.10 "docker run --rm --network host networkstatic/iperf3 -c $LB -t 10 -P 4 -J 2>/dev/null" | gbps)"

echo "== Latency + jitter (100 pings)"
[[ -n $diff ]] && { set -- $diff; echo "  pod $1 -> pod $2, different hosts:  $(lat cli-$1 "$(ip srv-$2)")"; }
[[ -n $same ]] && { set -- $same; echo "  pod $1 -> pod $2, same host:        $(lat cli-$1 "$(ip srv-$2)")"; }
echo "  pod -> internet (1.1.1.1):          $(lat cli-$w1 1.1.1.1)"
echo "  dock-prod -> node ${VIP%.*}.62:       $("${SSH[@]}" hughboi@10.10.10.10 "ping -c 50 -i 0.2 -q ${VIP%.*}.62" | awk -F'[/ ]' '/rtt/{printf "avg %s ms, jitter %s ms\n", $8, $10}')"
[[ -n $diff ]] && { set -- $diff; echo "  under load (link saturated):        $(kubectl -n $NS exec cli-$1 -- sh -c "iperf3 -c $(ip srv-$2) -t 12 -P 4 >/dev/null 2>&1 & sleep 2; ping -c 100 -i 0.05 -q $(ip srv-$2)" 2>/dev/null | awk -F'[/ ]' '/rtt/{printf "avg %s ms, jitter %s ms\n", $8, $10}')"; }

echo "== Links"
for h in $(nodes | awk '{print $6}' | sort -u) 10.10.10.1; do
  "${SSH[@]}" root@$h 'n=$(ls /sys/class/net | grep -E "^(en|eth)" | while read i; do [ "$(cat /sys/class/net/$i/operstate)" = up ] && echo $i; done | head -1); echo "  $(hostname) $n: $(cat /sys/class/net/$n/speed) Mb/s, MTU $(cat /sys/class/net/$n/mtu)"'
done
