---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Cluster platform

What the apps stand on. One folder per component: `values.yaml` is the Helm chart's settings, and the comment at its top says why each one is set. The chart and its version are in `argocd/apps/<component>.yaml`. Plain manifests and encrypted secrets that belong to no chart go through `kustomization.yaml` (Argo CD app `platform-config`).

| Folder | What it does | Read more |
|---|---|---|
| `alloy` | Ships pod logs and Kubernetes events to the central Loki | [10](../../../../docs/9-talos/10-Observability.md) |
| `argocd` | Argo CD itself; it manages its own chart | [9](../../../../docs/9-talos/09-GitOps-ArgoCD.md) |
| `blackbox` | How each kind of uptime probe is done (the list of sites is in the central Prometheus) | [10](../../../../docs/9-talos/10-Observability.md) |
| `cert-manager` | Let's Encrypt certificates through Cloudflare DNS, and the cluster's internal CA | [7](../../../../docs/9-talos/07-Certificates-DNS-Ingress.md) |
| `descheduler` | Moves pods off a full node after a drain; Kubernetes never does that by itself | [12](../../../../docs/9-talos/12-Operations.md) |
| `etcd-backup` | Nightly encrypted etcd snapshot to TrueNAS, 14 days kept | [13](../../../../docs/9-talos/13-Rebuild-DR.md) |
| `external-dns` | Writes the cluster's names into BIND, only under `talos.hughboi.cc` | [7](../../../../docs/9-talos/07-Certificates-DNS-Ingress.md) |
| `headlamp` | Web page for the cluster, acting with the rights of whoever signed in | [15](../../../../docs/9-talos/15-SSO.md) |
| `kyverno` | Policies, in audit mode: reports, blocks nothing | [18](../../../../docs/9-talos/18-Policy.md) |
| `longhorn` | Replicated volumes on the workers' data disks; the nightly backup jobs | [6](../../../../docs/9-talos/06-Storage-Longhorn.md) |
| `monitoring` | Prometheus and Alertmanager, the homelab's own alert rules, the peer of the central Alertmanager | [10](../../../../docs/9-talos/10-Observability.md) |
| `network` | Only Longhorn's pods may reach the Storage network; only Traefik and Homepage may call Longhorn's UI, and only their known callers Prometheus and Alertmanager: none of the three has a login of its own | [5](../../../../docs/9-talos/05-Networking-Cilium.md) |
| `oauth2-proxy` | Pocket ID sign-in for pages with no login of their own | [15](../../../../docs/9-talos/15-SSO.md) |
| `policy-reporter` | Turns Kyverno's reports into metrics | [18](../../../../docs/9-talos/18-Policy.md) |
| `pyrra` | Service level objectives as code (`slos/`) | [19](../../../../docs/9-talos/19-SLOs.md) |
| `reloader` | Restarts an app when one of its secrets or ConfigMaps changes | [8](../../../../docs/9-talos/08-Secrets-SOPS.md) |
| `routes` | Addresses of the platform's own web pages, and the sign-in in front of them | [7](../../../../docs/9-talos/07-Certificates-DNS-Ingress.md) |
| `tetragon` | Watches for shells and network tools started inside app containers; never blocks | [21](../../../../docs/9-talos/21-Runtime-Security.md) |
| `traefik` | The cluster's front door, `10.10.30.71`, and the wildcard certificate | [7](../../../../docs/9-talos/07-Certificates-DNS-Ingress.md) |
| `trivy-operator` | Scans running images for known holes and packed-in secrets | [20](../../../../docs/9-talos/20-Vulnerability-Scanning.md) |

Cilium, the network itself, is not here: its settings are in `talos/lab` because it must exist before Argo CD does, and its Argo CD app is the only one synced by hand.

- Change a setting: edit `values.yaml`, read the rendered difference (`kubectl diff`), merge; Argo CD applies it.
- Change a secret: `apps/kubernetes/talos/secret.sh edit platform/<name>.sops.yaml` ([chapter 8](../../../../docs/9-talos/08-Secrets-SOPS.md)).
- New component: a folder here, an Application in `argocd/apps/`, and a row in this table.
