---
tags: [area/talos, type/guide]
---

# 1. Concepts

Read this once before building. Every later chapter uses these words without explaining them again.

## Kubernetes in one page

Kubernetes runs **containers** on a group of machines (**nodes**) and keeps them running. You tell it the *desired state* ("3 copies of this web app, reachable at this name") as YAML documents, and its controllers work continuously to make reality match.

| Term | Plain meaning |
|---|---|
| **Control plane** | The cluster's brain: the **API server** (everything talks to it), **etcd** (the database holding all desired state), the **scheduler** (picks a node for each pod) and **controller-manager** (the loops that fix differences) |
| **Worker** | A node that runs your applications |
| **Pod** | One or more containers that run together on one node, sharing an IP. The smallest unit Kubernetes schedules |
| **Deployment** | "Keep N identical pods running." Replaces pods that die and rolls out new versions |
| **StatefulSet** | Like a Deployment, but each pod keeps a stable name and its own volume (databases) |
| **Service** | A stable virtual IP/DNS name in front of a set of pods. Pods come and go; the Service stays |
| **LoadBalancer Service** | A Service that also gets an IP on your **real** network (here: 10.10.30.70–79) |
| **Ingress / IngressRoute** | HTTP routing rules: "requests for `home.talos.hughboi.cc` go to this Service". Traefik implements them |
| **Namespace** | A folder for objects. Each app gets its own |
| **PersistentVolumeClaim (PVC)** | "I need 5 GiB of disk." A **StorageClass** (Longhorn) creates the volume |
| **Secret / ConfigMap** | Configuration handed to pods: secret values / plain values |
| **CRD** | Custom Resource Definition: a new object type added by an add-on (e.g. `Certificate` from cert-manager) |
| **Helm chart** | A packaged, configurable bundle of YAML. You install it with a *values* file |
| **Kustomize** | Builds YAML from a folder of files plus patches (`kustomization.yaml`). No templating |
| **Operator** | A controller that manages something complex for you (Prometheus Operator, Longhorn) |
| **kubectl** | The command-line client for the API server |

## Why three control planes

etcd needs a **majority** (quorum) of its members to accept writes. With 3 members, 2 is a majority, so one control plane can be down (rebooting, broken) and the cluster keeps working. With 2 members you'd need both, which is worse than 1. Always use an odd number.

Clients reach "the" API through a **VIP** (virtual IP, 10.10.30.50): Talos makes exactly one control plane answer for it. If that node goes away gracefully the VIP moves in about 1 second; after a crash it takes up to about 60–90 seconds (the old holder's lease has to expire). Inside the cluster nothing waits for that: every node runs **KubePrism**, a local load balancer on `localhost:7445` that spreads API calls over all three API servers.

## Talos Linux

Talos is an operating system that **only** runs Kubernetes:

- **No SSH, no shell, no package manager.** You manage it through an API with `talosctl`.
- **Immutable:** the system partition is read-only and replaced as a whole image on upgrade.
- **One YAML file per node** (the *machine config*) describes everything: disk, network, hostname, Kubernetes settings. Change the file, apply it, done.
- **Maintenance mode:** a freshly booted Talos ISO waits on the network for a config. You push it with `talosctl apply-config --insecure`; it installs to disk and reboots into the real system.
- **Image Factory** (`factory.talos.dev`) builds Talos images with **system extensions** baked in (here: the QEMU guest agent and the iSCSI/util-linux tools Longhorn needs). A *schematic* lists the extensions; its hash is the image ID.

## Networking

| Term | Here |
|---|---|
| **Node network** | 10.10.30.0/24 (VLAN 30), a real LAN. Nodes have static IPs (.51–.53, .61–.63) |
| **Pod network** | 10.244.0.0/16 (a /24 per node). Pod IPs only exist inside the cluster |
| **Service network** | 10.96.0.0/12. Virtual IPs for Services (the API is 10.96.0.1) |
| **CNI** | The plugin that wires pods together. Here **Cilium** (eBPF in the kernel) |
| **kube-proxy replacement** | Cilium also implements Service load balancing, so `kube-proxy` is disabled |
| **Native routing** | Pod traffic between nodes goes straight over the LAN: each node has a route to every other node's pod network. (The alternative, a VXLAN tunnel, wraps it in UDP; it measured half as fast here) |
| **L2 announcements** | For a LoadBalancer IP, one node answers ARP ("10.10.30.71 is at my MAC"), so the LAN can reach it |

How a browser reaches an app:

```text
browser → DNS: prometheus.talos.hughboi.cc? → BIND9 (10.10.10.8): 10.10.30.71 (wildcard, written by ExternalDNS)
        → ARP: who has 10.10.30.71? → the worker holding Cilium's lease for it answers
        → TCP :443 → Cilium (eBPF) → a Traefik pod → TLS with the *.talos wildcard certificate
        → Host: prometheus.talos.hughboi.cc matches an IngressRoute → Service → the Prometheus pod
```

## Storage

Pods are disposable; data must not be. **Longhorn** gives each PVC a block device whose data is **replicated** to two of the three workers' dedicated data disks. If a worker dies, the pod restarts on another worker and reattaches the surviving replica. Longhorn also takes **snapshots** and **backups** (copies to TrueNAS over NFS, chapter 6). A replica is *not* a backup: a deleted file is deleted in both replicas instantly.

## GitOps

**Git is the source of truth.** Every Helm values file, manifest and (encrypted) secret lives in this repo. **Argo CD** runs in the cluster, watches the repo and *reconciles*: if the cluster differs from git (someone changed something by hand, or you merged a PR), Argo makes the cluster match git again. Changing anything = a pull request. Rolling back = `git revert`. Rebuilding = install Argo CD and point it at the repo.

## Secrets in git

Secrets are committed **encrypted** with **SOPS** using **age** keys. A file is encrypted to several public keys (the Mac's, the homelab key on Athena, the cluster's); any matching private key can decrypt it. Argo CD's repo-server has the cluster's private key and decrypts with **KSOPS** while building the manifests, so plaintext only ever exists inside the cluster.

## Observability

| Signal | Tool | Question it answers |
|---|---|---|
| Metrics | Prometheus (scrapes `/metrics` endpoints every 30s) | How busy/healthy is X over time? |
| Logs | Loki (fed by Alloy) | What did X print? |
| Alerts | Alertmanager → ntfy + Discord (the **central** one on the monitor VM, paired with this cluster's own since 2026-11-07) | Tell me when something is wrong |
| Synthetic checks | blackbox exporter | Is the app actually reachable, as a user sees it? |
| Dashboards | Grafana | Show me all of the above |
| Dead man's switch | healthchecks.io | Tell me if the alerting itself died |

Next: [2 · Build from code](02-Build-From-Code.md)
