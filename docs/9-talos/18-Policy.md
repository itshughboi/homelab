---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 18 · Policy as code (Kyverno)

Goal (2026-12-17): the cluster's rules live in git as policies, and the cluster checks every resource against them: when an app is applied, and again in the background for what already runs. Kyverno does the checking. Policy Reporter turns its results into metrics for Grafana.

## Where it is

| What | Where |
|---|---|
| Kyverno (chart) | `apps/kubernetes/talos/argocd/apps/kyverno.yaml`, values in `apps/kubernetes/talos/platform/kyverno/values.yaml` |
| The policies | `apps/kubernetes/talos/platform/kyverno/policies/`, one file each, Argo CD app `kyverno-policies` |
| Policy Reporter (metrics only) | `apps/kubernetes/talos/argocd/apps/policy-reporter.yaml`, values in `apps/kubernetes/talos/platform/policy-reporter/values.yaml` |
| Results | Grafana, folder Talos, dashboard **Kyverno policies** (`apps/docker/monitoring/grafana/dashboards/Talos/kyverno.json`) |
| Alert | KyvernoDown (`apps/kubernetes/talos/platform/monitoring/homelab-rules.yaml`) |

## Audit first

Every policy starts with `validationActions: [Audit]`: a resource that breaks it is still applied, and the failure goes into a policy report. The webhooks fail open (`forceFailurePolicyIgnore` in the values), so a Kyverno that is down or slow never stops a deploy. Nothing in the cluster behaves differently because Kyverno is there.

A policy moves to blocking (`validationActions: [Deny]`) once the dashboard shows no failures for it, or only ones with a written exception. With the first blocking policy, `forceFailurePolicyIgnore` goes off too: otherwise a Kyverno that is down would let everything through without anyone deciding that.

## The policies

| Policy | Checks | Why |
|---|---|---|
| `require-pinned-image-tag` | Every image has a version tag other than `latest`, or a digest | Renovate proposes the next version; a restart never changes what runs |
| `require-memory-and-cpu` | Every container has a memory request, a memory limit and a CPU request | The scheduler places pods where there is room; one runaway pod can't starve a node. `talos/lab/scripts/memory-report.sh 7d` suggests the numbers |
| `require-pod-security-label` | Every namespace except `kube-system` sets `pod-security.kubernetes.io/enforce` | The last step of [Pod security](16-Pod-Security.md): no namespace gets a level nobody chose |
| `disallow-default-namespace` | No pod runs in `default` | Every app has its own namespace; a pod in `default` was applied by hand or by mistake |

Pod Security admission already blocks privileged pods, host access and the rest of its level in every namespace that enforces one ([Pod security](16-Pod-Security.md)), so these policies don't repeat it.

## In CI

Every PR that changes a Talos app or the platform runs the job **Kyverno policies (informational)**: it renders the changed folders as Argo CD would and runs the same policies over them with the Kyverno CLI (in the CI image, `.gitea/images/ansible/Dockerfile`, version kept current by Renovate). While the policies audit, the job shows what would fail and never turns the PR red; with the first blocking policy, its `|| true` goes, so a change that breaks it is stopped in review instead of by the cluster after the merge. Helm-chart apps (Traefik, Longhorn, the charts in `argocd/apps/`) aren't rendered there; the cluster's own reports cover them.

## Day to day

- **See what fails:** the Grafana dashboard, or `kubectl get policyreports -A` (per namespace) and `kubectl get clusterpolicyreports` (namespaces themselves).
- **Fix a failure:** change the app in git (its folder in `apps/kubernetes/talos/apps/`, or its chart values), merge. The row goes once the background scan runs again (every hour).
- **Add a policy:** a new file in `apps/kubernetes/talos/platform/kyverno/policies/`, in audit mode, with the `policies.kyverno.io/title`, `category` and `severity` annotations the dashboard groups by. Kyverno's newer policy kinds (`ValidatingPolicy`, CEL expressions): the older `ClusterPolicy` kind is deprecated and due to go in Kyverno 1.20.
- **An exception:** a `matchConditions` entry in the policy that leaves out the resource, with a comment saying why. Longhorn and node-exporter are the expected ones (they need the node).

## Check it after a merge

```sh
kubectl -n kyverno get pods
kubectl get validatingpolicies
kubectl get policyreports -A
```

All Kyverno pods Running, the four policies listed, and reports in the app namespaces within an hour. The Grafana dashboard fills from Policy Reporter's metrics a few minutes later.
