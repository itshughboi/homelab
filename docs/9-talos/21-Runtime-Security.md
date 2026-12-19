---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 21 · Runtime security (Tetragon)

Goal (2026-12-18): know when something runs inside an app container that shouldn't. Vulnerability scanning ([20](20-Vulnerability-Scanning.md)) says what an image could be attacked through; this watches what actually happens once it runs. Tetragon is Cilium's runtime security agent: an eBPF program in each node's kernel sees every process start, file access or connection it is told to, with the pod it belongs to.

## Where it is

| What | Where |
|---|---|
| Tetragon (chart) | `apps/kubernetes/talos/argocd/apps/tetragon.yaml`, values in `apps/kubernetes/talos/platform/tetragon/values.yaml` |
| Its events | the central Loki: `{cluster="talos", namespace="kube-system", container="export-stdout"}` |
| The alert | `ShellInAppContainer` in `apps/docker/monitoring/loki/rules/fake/alerts.yaml` (Loki's ruler) |
| Its metrics | the cluster's Prometheus (ServiceMonitors), remote-written to the central one |

## What it watches today

Only process starts (`PROCESS_EXEC`), and of those only shells (`sh`, `bash`, `dash`, `ash`, `zsh`, `ksh`) and network tools (`nc`, `socat`, `nmap`, `curl`, `wget`) started inside the app namespaces. Left out on purpose: the kubelet's exec probes (`health_check`) and the platform's own namespaces (kube-system, cilium, longhorn-system, argocd, monitoring and the other controllers), which run shells by design. Export is capped at 600 events a minute, so a loop can't flood Loki.

It watches; it blocks nothing. Tetragon can also kill a process or deny a system call (tracing policies with an action); that comes once a few weeks of events show what normal looks like.

## The agent

One Tetragon pod per node in `kube-system`, which Talos exempts from Pod Security: the agent needs the host's PID namespace and its BPF filesystem ([16](16-Pod-Security.md)). Its `export-stdout` sidecar writes the events as JSON lines, and the cluster's Alloy ships them like any pod log.

## When `ShellInAppContainer` fires

1. Grafana, Explore, Loki: `{cluster="talos", container="export-stdout"} |= "<pod>" | json` shows the full command line, the parent process and the user.
2. **Expected:** you ran `kubectl exec`, or the app's entrypoint is a shell script (then it fires at every start of that pod). Add its exact command line to the known noise in the rule (`apps/docker/monitoring/loki/rules/fake/alerts.yaml`; it lists Homepage's resources widget and FreshRSS's log pipe), never a whole namespace: a shell an attacker starts in that app must still fire. The event itself stays in Loki either way.
3. **Unexpected:** treat the pod as compromised. Note what it ran and where it connected, delete the pod (the Deployment makes a clean one), check its image ([20](20-Vulnerability-Scanning.md)) and what its service account can do.

## Check it after a merge

```sh
kubectl -n kube-system get pods -l app.kubernetes.io/name=tetragon -o wide
```

One Running pod per node (the control planes included).

```sh
kubectl -n mealie exec deploy/mealie -- sh -c true
```

Within a minute a `process_exec` line for `/bin/sh` from that pod appears in Loki, and `ShellInAppContainer` arrives on ntfy shortly after (info). If the pods crash instead, the node's kernel lacks something Tetragon needs (BTF): `kubectl -n kube-system logs ds/tetragon -c tetragon` says what.
