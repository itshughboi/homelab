---
tags: [area/talos, type/readme]
reviewed: 2026-12-18
---

# 9 · Talos Kubernetes

> **Route: Talos**, live on the mini PCs since 2026-10-25: 6 VMs on pve-srv-2/3/4 (three hosts since 2026-11-07), VLAN 30 (VIP `10.10.30.50`, control planes `.51-.53`, workers `.61-.63`, LoadBalancer pool `.70-.79`), built with **OpenTofu** ([opentofu/talos](../../opentofu/talos/README.md)), then `talos/lab/scripts/bootstrap.sh` (Cilium) and `apps/kubernetes/talos/deploy.sh` (Argo CD). Check everything with `talos/lab/scripts/verify.sh`; measure the network with `talos/lab/scripts/net-audit.sh`; size memory requests/limits from real use with `talos/lab/scripts/memory-report.sh 7d` (after a week of normal use: request ≈ typical, limit ≈ 2 × peak).
>
> **Chapters 2 to 4 describe the build from code** (OpenTofu, then the two scripts, then Argo CD). The first lab's build by hand is retired (see [The manual build (retired)](#the-manual-build-retired) below). The old lab's config is in `talos/_sunset/lab-pve-srv-1/`. The other route is [Docker](../6-docker/index.md) (k3s was never built: [retired](../_sunset/7-k3s/index.md)); which to use for what: [Deployment routes](../Deployment-Routes.md).

This section is the runbook for the Talos Kubernetes cluster: how it is built from code, why each piece is there, how to run it day to day, and how to rebuild it from nothing. It is written for someone who has never built a Kubernetes cluster. Every step is a command you type (or a screen you click through), followed by how to check it worked.

> [!NOTE]
> The cluster is built from the files in git: OpenTofu (`opentofu/talos`) makes the VMs and installs Talos from `talos/lab/`, `talos/lab/scripts/bootstrap.sh` installs Cilium, and `apps/kubernetes/talos/deploy.sh` installs Argo CD, which applies everything else. Chapters 5 to 11 explain each component and still show the plain Helm and `kubectl` commands behind it, so you can follow what the code does and fix it by hand when something fails.

---

## What you end up with

```text
                    You (laptop: talosctl, kubectl, helm, sops)
                                    │
 ┌──────────────────────────────────┼────────────────────────────────────────────────────────────────────┐
 │ Mini-PC Proxmox cluster pve-srv-2/3/4 (one control plane + one worker on each), VLAN 30, gateway .254 │
 │                                                                                                       │
 │  Kubernetes API VIP 10.10.30.50:6443 (held by one control plane at a time)                            │
 │  ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ ┌──────────────┐ │
 │  │ cp1 .51      │ │ cp2 .52      │ │ cp3 .53      │ │ w1 .61       │ │ w2 .62       │ │ w3 .63       │ │
 │  │ etcd, API,   │ │ etcd, API,   │ │ etcd, API,   │ │ apps +       │ │ apps +       │ │ apps +       │ │
 │  │ scheduler    │ │ scheduler    │ │ scheduler    │ │ Longhorn     │ │ Longhorn     │ │ Longhorn     │ │
 │  └──────────────┘ └──────────────┘ └──────────────┘ └──────────────┘ └──────────────┘ └──────────────┘ │
 │  LoadBalancer IPs 10.10.30.70–79 (Cilium answers ARP for them): Traefik .71                           │
 └───────────────────────────────────────────────────────────────────────────────────────────────────────┘
        DNS: BIND9 on Athena 10.10.10.8 (*.talos.hughboi.cc → 10.10.30.71, written by ExternalDNS)
        Backups: the six VMs → PBS (Longhorn/etcd → TrueNAS NFS on VLAN 40)   Git: Gitea on Athena (Argo CD reads it)
```

| Layer | What runs | Chapter |
|---|---|---|
| Hardware / hypervisor | Proxmox VE 9 on the mini PCs `pve-srv-2/3/4`, 6 VMs (built by OpenTofu, `opentofu/talos`) | [2](02-Build-From-Code.md) |
| Operating system | Talos Linux v1.14.4 (immutable, no SSH, managed by API) | [2](02-Build-From-Code.md), [4](04-Changing-The-Cluster.md) |
| Kubernetes | v1.37.0, 3 control planes (etcd quorum) + 3 workers | [2](02-Build-From-Code.md), [4](04-Changing-The-Cluster.md) |
| Pod network + LoadBalancers | Cilium 1.20.3 (eBPF, kube-proxy replacement, L2 announcements) | [5](05-Networking-Cilium.md) |
| Storage + backups | Longhorn 1.13 (2 replicas); daily backups to TrueNAS NFS over VLAN 40 | [6](06-Storage-Longhorn.md) |
| Ingress, TLS, DNS | Traefik, cert-manager (Let's Encrypt via Cloudflare), ExternalDNS → BIND9 | [7](07-Certificates-DNS-Ingress.md) |
| Secrets | SOPS + age in git, decrypted in-cluster by KSOPS | [8](08-Secrets-SOPS.md) |
| GitOps | Argo CD: git is the source of truth for everything above | [9](09-GitOps-ArgoCD.md) |
| Observability | A small Prometheus and Alloy in-cluster; metrics, logs and alerts go to the **central** stack on the monitor VM (Prometheus, Loki, Grafana, Alertmanager → ntfy + Discord); the cluster's Grafana and Loki are retired | [10](10-Observability.md) |
| Applications | 16 app folders, one per app | [11](11-Apps.md) |

## How to use this runbook

- **First build:** [1 · Concepts](01-Concepts.md), then [2 · Build from code](02-Build-From-Code.md) and [3 · Bootstrap GitOps](03-Bootstrap-GitOps.md). Chapters 5 to 11 explain what Argo CD installs; read them to understand it, not to type it. Destroy to all green took about 35 minutes on 2026-11-07 ([13.2](13-Rebuild-DR.md#the-whole-cluster-is-gone-the-host-is-fine)).
- **Changing it:** [4 · Changing the cluster](04-Changing-The-Cluster.md) (patches, nodes, versions: where each change lives and how it is applied).
- **Running it:** [12 · Operations](12-Operations.md) (upgrades, maintenance, capacity).
- **Something broke:** [14 · Troubleshooting](14-Troubleshooting.md), every problem hit so far with its cause and fix.
- **Lost it all:** [13 · Disaster recovery](13-Rebuild-DR.md), the fastest path back, in order.

| # | Chapter | You learn |
|---|---|---|
| 1 | [Concepts](01-Concepts.md) | The vocabulary: what every moving part is, in plain words |
| 2 | [Build from code](02-Build-From-Code.md) | The inputs, what must exist first, `tofu apply` end to end, talosconfig and kubeconfig |
| 3 | [Bootstrap GitOps](03-Bootstrap-GitOps.md) | Cilium, the bootstrap secrets, Argo CD and the app of apps, what done looks like |
| 4 | [Changing the cluster](04-Changing-The-Cluster.md) | Day-2 changes from code: patches, nodes, Talos and Kubernetes versions |
| 5 | [Networking: Cilium](05-Networking-Cilium.md) | Pod network, LoadBalancer IPs, Hubble |
| 6 | [Storage: Longhorn](06-Storage-Longhorn.md) | Replicated volumes, backups, restore drill |
| 7 | [Ingress, certificates, DNS](07-Certificates-DNS-Ingress.md) | Traefik, Let's Encrypt, ExternalDNS |
| 8 | [Secrets](08-Secrets-SOPS.md) | Encrypting secrets so they can live in git |
| 9 | [GitOps: Argo CD](09-GitOps-ArgoCD.md) | Making git the source of truth |
| 10 | [Observability](10-Observability.md) | Metrics, logs, alerts, uptime checks |
| 11 | [Applications](11-Apps.md) | How apps are laid out, adding/parking/retiring one |
| 12 | [Operations](12-Operations.md) | Day-2: upgrades, maintenance, resizing, capacity |
| 13 | [Disaster recovery](13-Rebuild-DR.md) | What's backed up where, rebuild order, drills |
| 14 | [Troubleshooting](14-Troubleshooting.md) | Symptom → cause → fix |
| 15 | [Single sign-on](15-SSO.md) | Pocket ID logins for Argo CD, Grafana, and (via oauth2-proxy) the rest |
| 16 | [Pod security](16-Pod-Security.md) | Every namespace enforces "restricted" unless it has a written reason not to |
| 17 | [Homepage health score](17-Homepage-Health.md) | How the dashboard scores the lab: the six chips, their colours, Healthy / Degraded / Critical |
| 18 | [Policy as code](18-Policy.md) | Kyverno: the cluster's rules in git, reported first, enforced once they pass |
| 19 | [SLOs](19-SLOs.md) | Pyrra: how reliable Gitea, ntfy, Immich and DNS are, against a target, with an error budget |
| 20 | [Vulnerability scanning](20-Vulnerability-Scanning.md) | Trivy Operator: fixable vulnerabilities and secrets in every running image, misconfigured workloads and roles, rescanned daily |
| 21 | [Runtime security](21-Runtime-Security.md) | Tetragon: which shells and network tools start in the app containers, as events in Loki and an alert |

### The manual build (retired)

How the cluster was built by hand before OpenTofu (the first lab: 5 VMs on pve-srv-1, VLAN 10, VM IDs 801-805), retired 2026-12-01 and kept for reference, not maintained: [prerequisites](_sunset/02-Prerequisites.md), [Proxmox VMs](_sunset/03-Proxmox-VMs.md), [Talos install](_sunset/04-Talos-Install.md).

## Conventions

- Commands run **on your laptop** in the repo root unless the step says *on Proxmox*.
- Before any `talosctl` or `kubectl` command: `source talos/lab/env.sh`. It points `TALOSCONFIG` and `KUBECONFIG` at the gitignored folder `rendered/` under `talos/lab/` (never committed).
- `<angle brackets>` are values you substitute.
- *Verify* blocks show what success looks like.

## Where things live in the repo

| Path | What |
|---|---|
| `opentofu/talos/` | OpenTofu: the six VMs, Talos install and etcd bootstrap |
| `talos/proxmox/` | Image Factory schematic, the older VM creation script |
| `talos/lab/` | Machine-config patches, node files, Cilium values, encrypted cluster secrets |
| `talos/stress/` | Cluster-agnostic stress/chaos test |
| `apps/kubernetes/talos/platform/` | Helm values and manifests for every platform component |
| `apps/kubernetes/talos/argocd/` | Argo CD root app, project, platform Applications, app generator |
| `apps/kubernetes/talos/apps/<app>/` | One folder per app (Kustomize + encrypted secrets) |
| `apps/kubernetes/talos/_sunset/` | Retired apps, kept for reference, never deployed |
| `.sops.yaml` (repo root) | Who can decrypt which secrets |

## Current state (from the repo, 2026-11-30)

| Item | State |
|---|---|
| Cluster | 6 nodes: 3 control planes + 3 workers, one of each on pve-srv-2, -3 and -4 (`talos/lab/nodes.txt`); Talos v1.14.4 (`talos/lab/env.sh`), Kubernetes v1.37 |
| Apps | 16 app folders in `apps/kubernetes/talos/apps/`, none parked in git; the retired ones are in `apps/kubernetes/talos/_sunset/` |
| GitOps | Argo CD live since 2026-10-21 (auto-sync, KSOPS); Renovate PRs since 2026-10-22 |
| TLS | The wildcard `*.talos.hughboi.cc` is requested from `letsencrypt-production` and the Cloudflare token is in git (`platform/cloudflare-token-secret.sops.yaml`) |
| Alerts | Routed by the central Alertmanager on the monitor VM (since 2026-10-22): ntfy, Discord, healthchecks.io dead man's switch; the in-cluster Alertmanager is its HA peer since 2026-11-07 |
| Backups | Longhorn and etcd (age-encrypted) backups to TrueNAS NFS nightly, over each node's VLAN 40 card; the daily PBS backup of the six VMs is a second copy (`proxmox/backup-jobs.json`, job `talos-nodes`) |

> [!NOTE] TODO(owner): git has the Cloudflare token and the production issuer; confirm on the cluster that the served certificate is the Let's Encrypt wildcard (7.1 *Verify*).

Known gaps and the improvement roadmap are tracked in [12 · Operations](12-Operations.md#roadmap).
