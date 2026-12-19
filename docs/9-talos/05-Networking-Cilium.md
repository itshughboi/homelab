---
tags: [area/talos, type/guide]
---

# 5. Networking: Cilium

Goal: pods can talk to each other, Services work, and `type: LoadBalancer` Services get a real LAN IP from 10.10.30.70–79.

**Cilium** is the CNI: it gives every pod an IP, connects pods across nodes, enforces NetworkPolicies and, because kube-proxy is disabled (`talos/lab/patches/controlplane.yaml`), it also implements Services (eBPF in the kernel instead of iptables rules). It also replaces MetalLB: its **L2 announcements** make one node answer ARP for each LoadBalancer IP.

## 5.1 Values

`talos/lab/cilium/values.yaml`, setting by setting:

| Setting | Value | Why |
|---|---|---|
| `ipam.mode` | `kubernetes` | Use the per-node pod CIDR Kubernetes assigns (10.244.N.0/24) |
| `kubeProxyReplacement` | `true` | Cilium implements Services (kube-proxy is disabled in the Talos config) |
| `routingMode: native`, `autoDirectNodeRoutes: true`, `ipv4NativeRoutingCIDR: 10.244.0.0/16` | | All nodes share one L2 segment, so pod traffic goes straight over the LAN with one route per node's pod CIDR. No VXLAN tunnel (5.4) |
| `bpf.masquerade: true` | | NAT and host routing in eBPF instead of iptables |
| `bandwidthManager: {enabled: true, bbr: true}` | | Fair queueing + BBR congestion control for pod traffic |
| `rollOutCiliumPods: true`, `operator.rollOutPods: true` | | Restart agents when their config changes. Without it, a values change updates the ConfigMap while the running agents keep the old datapath |
| `k8sServiceHost` / `k8sServicePort` | `localhost` / `7445` | Reach the API through **KubePrism** (Talos' local API load balancer). Without kube-proxy, the `kubernetes` Service IP doesn't work until Cilium is running, so Cilium can't use it to start |
| `securityContext.capabilities` | explicit list, no `SYS_MODULE` | Talos doesn't allow loading kernel modules from pods |
| `cgroup.autoMount.enabled: false`, `hostRoot: /sys/fs/cgroup` | | Talos already mounts cgroup v2 |
| `l2announcements.enabled` | `true` | Answer ARP for LoadBalancer IPs |
| `externalIPs.enabled` | `false` (no effect) | **No-op on chart 1.20:** with kube-proxy replacement Cilium always handles `spec.externalIPs`, and the chart writes no setting for it (key absent from `cilium-config`, checked 2026-11-07). The real protection for audit S-07 is the L2 policy's `externalIPs: false` (below): the nodes never answer ARP for an address put in `spec.externalIPs`, e.g. the gateway's. Plus Cilium's CVE-2020-8554 mitigation, on by default |
| `k8sClientRateLimit` | qps 20, burst 40 | L2 announcements use one Lease per Service; the defaults throttle them |
| `operator.replicas` | 2 | Survives a node loss |
| `hubble.relay/ui.enabled` | `true` | Flow visibility (5.5) |
| `hubble.tls.auto.method` | `cronJob` | Certificates made in-cluster; the default makes new random certs at every render, which GitOps would see as a permanent diff |
| `hubble.metrics` | `flows-to-world`, `drop`; TLS; ServiceMonitor | Flow metrics on each agent at `:9965` for the egress baseline (5.5). `tls.server.extraDnsNames` works around a chart bug (the cert job writes the certificate's name with a stray ` \| quote }}`). The ServiceMonitor checks the certificate against Hubble's CA and keeps `flows_to_world` for private addresses only |

## 5.2 Install

```bash
helm repo add cilium https://helm.cilium.io && helm repo update cilium
helm install cilium cilium/cilium -n kube-system --version 1.20.3 \
  -f talos/lab/cilium/values.yaml --wait --timeout 10m
```

*Verify:*

```bash
kubectl get nodes                                  # all 6 Ready within a minute or two
kubectl -n kube-system get pods -l k8s-app=cilium  # one per node, Running
cilium status --wait                               # optional (brew install cilium-cli): all OK
```

Then run the cluster checks in [2.6 Verify](02-Build-From-Code.md#26-verify). (`talos/lab/scripts/bootstrap.sh` runs this install for you, [3.1](03-Bootstrap-GitOps.md#31-cilium).)

## 5.3 LoadBalancer IP pool

`talos/lab/cilium/lb-pool.yaml` defines which IPs Services may get and who announces them:

```yaml
apiVersion: cilium.io/v2
kind: CiliumLoadBalancerIPPool
metadata:
  name: minipc-pool
spec:
  blocks:
    - start: 10.10.30.70        # keep outside the UniFi DHCP pool
      stop: 10.10.30.79
---
apiVersion: cilium.io/v2alpha1
kind: CiliumL2AnnouncementPolicy
metadata:
  name: minipc-l2
spec:
  loadBalancerIPs: true
  externalIPs: false            # LB-IPAM addresses only (S-07)
  nodeSelector:                 # workers announce; control planes stay out of the data path
    matchExpressions:
      - key: node-role.kubernetes.io/control-plane
        operator: DoesNotExist
```

```bash
kubectl apply -f talos/lab/cilium/lb-pool.yaml
```

*Verify end to end:*

```bash
kubectl create deploy hello --image=nginx --replicas=2
kubectl expose deploy hello --port=80 --type=LoadBalancer
kubectl get svc hello          # EXTERNAL-IP from 10.10.30.70-79
curl http://<EXTERNAL-IP>      # "Welcome to nginx!"
kubectl delete svc,deploy hello
```

(`kubectl create deploy` warns about PodSecurity "restricted": Talos **enforces** `baseline` and only **warns** about `restricted`. Expected.)

### Fixed IPs

A Service asks for a specific address with an annotation, so DNS and firewall rules never change:

```yaml
metadata:
  annotations:
    lbipam.cilium.io/ips: "10.10.30.71"
```

| IP | Service | Ports |
|---|---|---|
| 10.10.30.71 | `traefik/traefik` (all web traffic) | 80, 443 |
| 10.10.30.73 | `storage-exporters/truenas-graphite-push` (TrueNAS pushes Graphite, chapter 10.7) | 9109 |
| 10.10.30.74 | `monitoring/alertmanager-peer` (the central Alertmanager on the monitor VM reaches the in-cluster one) | 9093, 9094 TCP/UDP |

`syncthing/syncthing-sync` and `adguard/adguard-home` are LoadBalancer Services without a fixed address in git: each takes a free one from the pool (`kubectl get svc -A | grep LoadBalancer` shows which).

### How an L2 announcement works

For every LoadBalancer IP, Cilium elects one worker through a Kubernetes **Lease** (`kubectl -n kube-system get leases | grep l2announce`). That worker answers ARP for the IP, so the switch sends the traffic to it; eBPF then forwards each connection to a backend pod on any node. If the worker dies, another one takes the lease within seconds and sends a gratuitous ARP. Most Services use `externalTrafficPolicy: Cluster` for this reason: the announcing node may not run a backend pod itself. Traefik is the exception: `Local`, with one replica on every worker, so it sees the real client IP (chapter 9, Gitea webhook).

## 5.4 What the datapath looks like

| Property | Value | Note |
|---|---|---|
| Routing | **Native** (`cilium-dbg status`: `Network: Native, Host: BPF`) | Each node routes the other nodes' pod CIDRs via their LAN IPs. Pods are not reachable from outside the cluster (no routes on the UXG), which is fine: traffic comes in through LoadBalancer IPs |
| Masquerading | eBPF (`Masquerading: BPF`) | Pod traffic leaving the cluster is NATed to the node IP |
| Bandwidth manager | EDT + BBR | |
| MTU | auto → follows the NIC (9000, inherited from Proxmox `vmbr1`) | Fine without a tunnel. Jumbo frames on VLAN 10 are an accident of the bridge's MTU; see [Network-Map](../1-networking/Network-Map.md) |
| NetworkPolicy | **Default-deny ingress in every app namespace** (component `apps/kubernetes/talos/components/default-deny-ingress`, chapter 11), Cilium policies for LAN clients of LoadBalancer IPs | Verified 2026-10-20: allowed paths work, app-to-app blocked, no policy drops in live traffic |

Measured w1 → w2 with iperf3 (2026-10-20): **VXLAN tunnel 8.7 Gbit/s** (539 retransmits: pod MTU 9000 left no room for the 50-byte VXLAN header) → **native routing 14.1 Gbit/s**, 95% of node-to-node (14.9 Gbit/s at that moment). Changing the routing mode is disruptive for cross-node pod traffic for the ~40 s the agents take to restart: do it in a quiet moment.

## 5.5 Hubble (see the traffic)

Hubble records every flow Cilium handles: who talked to whom, on which port, allowed or dropped.

- UI: **https://hubble.hughboi.cc** (pick a namespace, watch the service map).
- CLI: `cilium hubble port-forward &` then `hubble observe --namespace monitoring --verdict DROPPED`. Dropped flows are the quickest way to find a NetworkPolicy blocking something (that's how the Longhorn metrics problem in chapter 6 shows up).

**Egress to the lab (metrics).** Each agent counts the connections pods open to anything outside the cluster (`hubble_flows_to_world_total`, by namespace, destination address and port; TCP counts SYNs, so one per connection). Prometheus keeps the private destinations only: those are what the egress baseline (Roadmap 5b) will block, so a week of this metric is the list of allows each app needs. In Grafana (central Prometheus, `cluster="talos"`):

```promql
sum by (source, destination, port, protocol) (increase(hubble_flows_to_world_total{cluster="talos"}[7d]))
```

Nodes are not "world" (their addresses are the `host` and `remote-node` identities), so node services don't show up here; the Talos host DNS is on the node, and the node itself forwards to BIND. `hubble_drop_total` (by reason and namespace) is the check once the baseline is in: a rise in `POLICY_DENIED` from a namespace is an allow it still needs.

## 5.6 Under GitOps

Argo CD manages Cilium as two Applications (chapter 9): `cilium` (the Helm chart) and `cilium-config` (the pool and policy). `cilium` is **manual sync** on purpose: a bad CNI change can cut every pod off the network, including Argo CD itself. Review the diff in Argo CD and sync it by hand, during a maintenance window. With `rollOutCiliumPods: true` the agents restart on their own after a config change; check `cilium-dbg status` afterwards. By hand: `helm upgrade cilium cilium/cilium -n kube-system --version 1.20.3 -f talos/lab/cilium/values.yaml`.

## 5.7 Host firewall (Talos ingress firewall)

Every node drops connections to its own services unless a rule allows them (patches: `NetworkDefaultActionConfig` + `NetworkRuleConfig` documents at the end of `common.yaml`, `controlplane.yaml`, `worker.yaml`). Before it, anything on the LAN could reach the kubelet, etcd, node-exporter and the control-plane metrics ports (etcd's on plain HTTP).

| Port | Service | Allowed from | Why |
|---|---|---|---|
| 6443, 50000 (CPs) | Kubernetes API, Talos API | anywhere | Authenticated (token, mutual TLS); kubectl/talosctl from workstations and Tailscale |
| 50000 (workers) | Talos API | nodes, pods | `talosctl` reaches workers through a control plane, which proxies |
| 50001 (CPs) | trustd | nodes | Workers fetch their certificates at boot |
| 2379-2380 (CPs) | etcd | the 3 control planes only | Peers and clients |
| 2381, 10257, 10259 (CPs) | etcd, controller-manager, scheduler metrics | nodes, pods | Prometheus |
| 4240, 4244, 9100, 10250 | Cilium health, Hubble, node-exporter, kubelet | nodes, pods | Cilium, Hubble Relay, Prometheus, API server, metrics-server |
| 2112, 9965 | Tetragon metrics, Hubble flow metrics (TLS) | pods | Prometheus (both agents are on the host network) |
| 53 tcp/udp | Talos host DNS (`169.254.116.108`) | pods | CoreDNS forwards external names to it |
| 8123 tcp, 1900/5353 udp (workers) | Home Assistant (hostNetwork) | pods (Traefik) + nodes; discovery from the LAN | Wherever HA lands |

"Nodes" = `10.10.30.0/24` (VLAN 30) plus the management network `10.10.10.0/24` (the central Prometheus on the monitor VM; Tailscale arrives as `10.10.80.10`), "pods" = `10.244.0.0/16`. Pods reach node services **from their own pod IPs** (Cilium doesn't masquerade pod-to-node traffic), so leaving the pod CIDR out breaks Prometheus, Hubble and DNS. Not affected: pod-to-pod traffic (NetworkPolicies, chapter 11), LoadBalancer IPs (Cilium handles them in eBPF before the firewall), loopback, replies to the node's own connections, ICMP (rate-limited).

**Change it safely: try mode.** A wrong rule can lock you out of the Talos API, so apply to one node with an automatic undo, check, then confirm:

```bash
talosctl -n <ip> apply-config -f rendered/<node>.yaml --mode=try --timeout 4m   # reverts by itself after 4 min
# check within the 4 minutes: talosctl -n <ip> version; kubectl get node; kubectl logs <pod on it>;
# kubectl top node; cilium-health status (5/5); DNS from a pod pinned to the node; Prometheus
# targets on the node scraped again; Grafana Uptime all green; CPs: etcd 3 healthy members
talosctl -n <ip> apply-config -f rendered/<node>.yaml --mode=no-reboot           # confirm (keeps it)
```

Order: one worker (canary), the other workers, the control planes one by one with the etcd leader last (`talosctl etcd members` + `etcd status` show which). Rolled out like this on 2026-10-20: every check passed on all five, and cp1 rebooted afterwards (drain, reboot, uncordon) came back with the firewall in place and etcd 3/3 healthy.

**Verify it blocks**, from a machine outside `10.10.30.0/24` and `10.10.10.0/24` (Tailscale arrives as `10.10.80.10`):

```bash
nc -z -G 3 10.10.30.50 6443    # open
nc -z -G 3 10.10.30.61 10250   # blocked (kubelet)
nc -z -G 3 10.10.30.51 2381    # blocked (etcd metrics)
talos-ro -n 10.10.30.61 get nftableschains   # ingress chain, policy drop
```

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| Nodes stay `NotReady` | Cilium not installed or crashing | `kubectl -n kube-system logs ds/cilium` |
| `EXTERNAL-IP` stays `<pending>` | Pool exhausted, or the requested IP is outside the pool / taken | `kubectl get ciliumloadbalancerippools`, check annotations |
| LB IP doesn't answer ping/ARP | No eligible node (policy selects workers only) or leases throttled | `kubectl -n kube-system get leases \| grep l2announce`; client rate limit values |
| Cilium agent fails on Talos | Missing capabilities / cgroup settings | Use the values above (Talos-specific) |
| After a firewall change: Prometheus targets down, Hubble peers unavailable, pods can't resolve | A rule without the pod CIDR (`10.244.0.0/16`) | Add it to the rule; the try mode reverts the bad version by itself |
| `talosctl -e <worker-ip>` times out | Workers' Talos API only accepts the cluster | Use the control-plane endpoints (`talosctl -n <worker-ip> …`) |

Next: [6 · Storage: Longhorn](06-Storage-Longhorn.md)
