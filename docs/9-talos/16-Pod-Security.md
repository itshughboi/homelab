---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 16 · Pod security

Goal (2026-12-02): nothing in the cluster runs privileged unless it has to, and every exception is written down here with its reason. Kubernetes' built-in Pod Security admission checks each pod against one of three levels, set per namespace with the label `pod-security.kubernetes.io/enforce`:

| Level | What it allows |
|---|---|
| `restricted` | Not root, no privilege escalation, every capability dropped (only `NET_BIND_SERVICE` may be added back), the runtime's seccomp profile, ordinary volume types only. The target for every app. |
| `baseline` | Blocks the clearly dangerous things (privileged, host network/PID/IPC, hostPath, host ports, extra capabilities) but lets a container run as root. For an image that only works as root, until it can be replaced. |
| `privileged` | Anything. Only for components that manage the node itself. |

Talos's own default (its API server admission config) is enforce `baseline`, warn and audit `restricted`, with `kube-system` exempt. A namespace's label overrides it.

## Where the label is set

- App namespaces with a `namespace.yaml` (apps/kubernetes/talos/apps/*): in that file.
- Namespaces Argo CD creates (`CreateNamespace=true` in `argocd/apps/*.yaml`): `managedNamespaceMetadata.labels` in the Application.
- `kube-system`: exempt by Talos, nothing to set.

## Check before enforcing

The API server can say, without changing anything, which running pods a level would refuse:

```sh
kubectl label --dry-run=server --overwrite ns <namespace> pod-security.kubernetes.io/enforce=restricted
```

No warning = the namespace already passes. Then change the image or the pod's `securityContext`, merge, check the pod runs and works, and only then set the label. An image can surprise: the AdGuard binary carries a file capability, so with every capability dropped the kernel refused to start it until `NET_BIND_SERVICE` was added back (2026-12-02).

The usual `securityContext` for `restricted`:

```yaml
spec:
  securityContext:          # the pod
    runAsNonRoot: true
    runAsUser: 1000         # the image's own non-root user if it has one
    runAsGroup: 1000
    fsGroup: 1000           # files on the volumes usable by that user
    seccompProfile: {type: RuntimeDefault}
  containers:
    - securityContext:      # each container, init containers too
        allowPrivilegeEscalation: false
        capabilities: {drop: ["ALL"]}
```

## Namespaces (audit of 2026-12-02)

| Namespace | Level | Why / state |
|---|---|---|
| adguard, argocd, cert-manager, external-dns, oauth2-proxy, storage-exporters, traefik, kubelet-serving-cert-approver | restricted | Pass; enforced since 2026-12-02 |
| kyverno, policy-reporter | restricted | From the start (2026-12-17): both charts set the restricted settings themselves |
| atuin | restricted | From the start (2026-12-19) |
| wallos | restricted | From the start (2026-12-22). The image's `startup.sh` needs root (usermod, chown, crond), so the pod runs as the image's `www-data` (82) with its own two start scripts instead: `apps/kubernetes/talos/apps/wallos/start.sh` and `scheduler.sh` (busybox `crond` and `crontab` were refused with every capability dropped; the scheduler is a shell loop with the same jobs) |
| liftr | restricted | From the start (2026-12-23): non-root (65532), read-only root filesystem, all capabilities dropped; its Postgres runs as 70 like Setbook's |
| pyrra | restricted | From the start (2026-12-17). If its chart doesn't set the restricted settings, the pod is refused and Argo CD shows it; then they go into `platform/pyrra/values.yaml` |
| cilium-secrets, default, kube-node-lease, kube-public | (Talos default) | No pods; covered when the cluster default becomes restricted |
| kube-system | exempt | Talos exempts it (CoreDNS, the API server's helpers, Cilium, Tetragon, which needs the host's PID namespace and BPF to watch processes) |
| longhorn-system | privileged | Longhorn manages block devices and iSCSI on the nodes: that is what storage is |
| monitoring | privileged | Only for node-exporter, which reads the host on purpose (host network and PID, hostPath). Grafana, Alloy and blackbox-exporter in the same namespace are hardened anyway |
| headlamp, homepage, ezbookkeeping (with its MySQL as uid 999), fasten-health | settings in place (PR psa-2), label after the check | Homepage runs as 1000 directly instead of the root entrypoint's PUID/PGID. (ntfy was retired from the cluster the same day, `_sunset/ntfy`) |
| paperless-ngx (gotenberg, tika, Postgres, Redis) | to fix | Missing settings only for these; paperless itself is in the row below |
| freshrss, syncthing, paperless-ngx (paperless itself), romm, mealie, hoarder, searxng | to fix | Images built to start as root (s6 / linuxserver style): their non-root mode, another image, or `baseline` with a reason |
| home-assistant | retired | Retired from the cluster 2026-12-02; it returns as a Home Assistant OS VM on Proxmox |
| tube-archivist | retired | Retired from the cluster 2026-12-12 (`_sunset/tube-archivist`); the Docker one on dock-prod is the real one |

Last step, once every namespace has its label: the Talos default becomes enforce `restricted` (cluster patch, `admissionControl` PodSecurity), so a new namespace is restricted unless it says otherwise, and a CI check fails a namespace without a label.
