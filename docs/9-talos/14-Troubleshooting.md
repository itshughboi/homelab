---
tags: [area/talos, type/runbook]
---

# 14. Troubleshooting

## 14.1 Method: walk the request path

When "the app doesn't load", follow the request from the browser inwards and stop at the first layer that fails:

| Layer | Check | Healthy looks like |
|---|---|---|
| DNS | `dig +short @10.10.10.8 app.talos.hughboi.cc` | `10.10.30.71` |
| L2 / LoadBalancer | `ping 10.10.30.71`; `kubectl -n kube-system get leases \| grep l2announce` | answers; a lease holder exists |
| TLS + Traefik | `curl -vk https://app.talos.hughboi.cc` | a response (any status); certificate CN `*.talos.hughboi.cc` |
| Route | `kubectl -n <ns> get ingressroute -o yaml` | Host matches, Service/port exist |
| Service → pods | `kubectl -n <ns> get endpointslices` | ready addresses |
| Pod | `kubectl -n <ns> get pods`; `describe pod`; `logs --previous` | Running, Ready, no restarts |
| Storage | `kubectl -n <ns> get pvc`; Longhorn UI | Bound; volume healthy |
| Node | `kubectl describe node <n>`; `talosctl -n <ip> dmesg` | Ready, no pressure, no OOM kills |

Cross-cutting tools: **Hubble** (dropped flows: NetworkPolicy), **Loki** (logs of anything, including Kubernetes events), **Prometheus/Alertmanager** (what changed when), **Argo CD diff** (did someone change it by hand?).

```bash
kubectl get events -A --sort-by=.lastTimestamp | tail -30     # the cluster's recent story
kubectl -n <ns> describe pod <pod>                            # events at the bottom: why it won't start
```

## 14.2 Everything that has gone wrong so far

### Building the cluster (Proxmox, Talos)

| Symptom | Cause | Fix |
|---|---|---|
| `jq: command not found`, empty schematic ID, ISO 404 | Proxmox doesn't ship `jq` | `apt install jq` |
| Maintenance mode but no IP | VM NIC on `vmbr0` (no uplink) | `bridge=vmbr1` |
| Leftover `vm-80X-disk-N` | Interrupted `qm create` | `lvremove` + `qm disk rescan` |
| Old `machine.network`/`machine.install` patches ignored | Talos ≥ 1.12 multi-document config | Typed documents ([4.6](04-Changing-The-Cluster.md#46-talos-config-cheat-sheet)) |
| `HostnameConfig` invalid (`auto` vs `hostname`) | Generated doc has `auto: stable` | `$patch: delete`, then a new one |
| `sops: no matching creation rules` | sops matches the input file name | `--filename-override <repo path>` |
| A node loop stops after the first node | `ssh`/`talosctl` read the loop's stdin | `ssh -n`, `</dev/null` |
| `talosctl -n <node>` fails while control planes are down | Proxied through the endpoints | `-e <ip> -n <ip>` |
| Nodes NotReady after bootstrap | No CNI yet | Install Cilium |
| `kubectl` hits `localhost:8080` | `KUBECONFIG` not set (zsh: `BASH_SOURCE` empty in `env.sh`) | `source talos/lab/env.sh` (has a zsh fallback) |
| Brief API timeouts while workers are stressed | CPU contention on the one hypervisor | Spread control planes across hosts; reserve CPU |
| Changed `cluster.etcd.extraArgs`, nothing happens | etcd only reads its arguments at start, and Talos won't restart etcd via the API (`doesn't support restart operation`) | Reboot each control plane (`talosctl reboot --drain`), one at a time |
| Scheduler/controller-manager targets down | Talos binds them to `127.0.0.1` | `bind-address: 0.0.0.0` in `KubeSchedulerConfig`/`KubeControllerManagerConfig` |
| `talosctl` in a pod: `nodes are not set` | The talos.dev credential has an endpoint but no node | `-n 10.10.30.50` (the API VIP: always a live control plane) |
| Dozens of `ContainerStatusUnknown` pods after a reboot | Rebooted without `--drain`; replacements kept landing on the node going down | Always `reboot --drain`; delete with `--field-selector=status.phase=Failed` |

### Platform

| Symptom | Cause | Fix |
|---|---|---|
| Most routes 404 | IngressRoutes carry an ingress-class annotation | Remove it (Traefik here has no class) |
| Second Traefik replica Pending | Topology spread counts tainted control planes | `nodeTaintsPolicy: Honor` |
| ExternalDNS ignores the Service | `external-dns.alpha.kubernetes.io/` prefix | `external-dns.kubernetes.io/` (≥ 0.20) |
| Wildcard certificate never Ready | No Cloudflare token / propagation checked against internal DNS | Token secret; `--dns01-recursive-nameservers-only` with public resolvers |
| Argo CD repo-server init crash: `/bin/sh` not found | `viaductoss/ksops:v4.5.1` has no shell | `command: ["/usr/local/bin/ksops", "install", "--with-kustomize", "/custom-tools"]` |
| Hubble certificates differ on every render | Template-time generation | `hubble.tls.auto.method: cronJob` |
| Cilium values changed but `cilium-dbg status` shows the old mode | Agents only read config at start; the chart doesn't roll them by default | `rollOutCiliumPods: true` (set); or `kubectl -n kube-system rollout restart ds/cilium deploy/cilium-operator` |
| Pod-to-pod throughput half of node-to-node, many retransmits | VXLAN tunnel with pod MTU = NIC MTU | Native routing on a flat L2 (done) |
| `kubectl apply` of a Namespace removed `privileged` | Applying a bare Namespace replaces labels set elsewhere | Put the label in the Namespace manifest, or create-if-missing only |
| Longhorn metrics "context deadline exceeded" | Longhorn 1.13 NetworkPolicy blocks Prometheus | `networkPolicies.metricsScrapeSources` |
| Longhorn backup `permission denied` while target `AVAILABLE` | NFS share squashes root | Mapall user on the TrueNAS share |
| Loki cache pods Pending | Chart default 8 GB memcached | Disable caches (single-binary lab) |
| All uptime checks use `http_2xx` | Relabel `regex: ""` dropped by the operator | `regex: "^$"` |
| ICMP checks fail | No permission for ping sockets | `net.ipv4.ping_group_range` sysctl |
| `info` alerts reach your phone | Custom Alertmanager config replaced the chart's inhibit rules | Restate them (chapter 10) |
| An app stops answering another app after the network policies | Default-deny: only same namespace, Traefik, monitoring, Homepage may connect | Go through Traefik (the app's URL), or add a policy next to the app (like `adguard/networkpolicy-lan.yaml`); `hubble observe --verdict DROPPED` shows the denied flow |
| A component's resources appear in `default` | The app's kustomization has no `namespace:` | `namespace: <app>` in every app's `kustomization.yaml` |
| Hubble full of `VLAN_FILTERED` drops | Untagged Proxmox VM NICs on a VLAN-aware bridge are trunks for every VLAN, so other VLANs' broadcasts reach the nodes | Harmless for Cilium; the fix is in the network (Network-Map finding 10) |
| `PodNotReady` alerts for finished Jobs | Naive custom rule | Use the chart's `KubePodNotReady` |
| `CPUThrottlingHigh` on databases | 300–500m CPU limits vs bursty load | 1 core limit |
| Node NotReady, kernel OOM-killer in `dmesg` | Worker over 85% memory, another app started | N+1 headroom; park apps; limits on everything |
| App pods all on one worker after maintenance | Kubernetes never rebalances | Descheduler (already running) |

### Apps (Docker → Kubernetes)

The full per-app table is in [apps/kubernetes/talos/README.md](../../apps/kubernetes/talos/README.md). The patterns behind it:

| Symptom | Cause | Fix |
|---|---|---|
| Postgres `initdb: directory … not empty` | `lost+found` at the volume root | `PGDATA` in a subdirectory |
| `permission denied` on the volume | Non-root image, root-owned block volume | `fsGroup` |
| DB `Access denied for user` | `MYSQL_USER` without `MYSQL_PASSWORD` | Set both |
| `panic … tcp://…` / `not a valid integer` | Service-link env vars (`FOO_PORT=tcp://…`) | `enableServiceLinks: false` |
| `exec: "serve": not found` | `command:` replaced the entrypoint | `args:` |
| Never Ready / killed by liveness | Probe hits an auth-protected or renamed URL, or wrong `Host` | Unauthenticated health endpoint, `Host` header |
| `ImagePullBackOff` from `gcr.io/zenika-hub` | Registry now returns 401 | `zenika/alpine-chrome:124` (Docker Hub) |
| 400 Bad Request behind Traefik | App doesn't trust the proxy | Trust the pod network (`trusted_proxies`) |

### DNS (BIND9 on Athena)

| Symptom | Cause | Fix |
|---|---|---|
| New view: every DNSSEC lookup SERVFAIL ("no valid signature found (DS)") | Image's built-in root key predates KSK-2024 (root signed with it since 2026-10-11) | Explicit `trust-anchors` with both KSKs (`initial-key`) |
| BIND 9.20: cold lookups of some names SERVFAIL | Host has no IPv6; 9.20's `max-recursion-queries` (32) spent on unreachable IPv6 servers | `named -4` |
| BIND 9.20 rock: no named logs in `docker logs` | Pebble doesn't forward service output by default | `--verbose` |
| Anyone could download the whole zone (AXFR) | No `allow-transfer` | `allow-transfer { key "tsig-key"; };` |
| Hand-edited zone file change not served | Dynamic zone (has `update-policy`) | `rndc freeze` → edit → `rndc thaw`; check `rndc zonestatus` |

### Your shell (zsh)

| Symptom | Cause | Fix |
|---|---|---|
| `for x in $list` runs once with everything | zsh doesn't word-split unquoted variables | `${=list}`, an array, or run the loop in `bash -c` |
| `no matches found: …` | zsh treats `*`/`[...]` in arguments as globs | Quote the argument |
| A file with `\xB7`-style escapes turns into invalid UTF-8 when piped | zsh's `echo` interprets backslash escapes | `printf '%s\n' "$var"` instead of `echo` |

## 14.3 Getting help

- Talos: `talosctl support` (bundles logs for a bug report); docs for the exact version.
- Every chart: its `values.yaml` (`helm show values <chart> --version <v>`) is the reference.
- `kubectl explain <kind>.spec` shows any CRD's fields (Longhorn, Cilium, cert-manager, …).

Back to the [overview](index.md).
