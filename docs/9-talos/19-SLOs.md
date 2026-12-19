---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 19 · SLOs (Pyrra)

Goal (2026-12-17): a number for how reliable the services everything depends on really are, against a target, so "is it getting worse?" has an answer. Each SLO (service level objective) says what fraction of checks must succeed over four weeks; what is left of the allowed failures is the error budget. Pyrra turns each SLO in git into Prometheus rules and burn-rate alerts, and shows them all on one page.

## Where it is

| What | Where |
|---|---|
| Pyrra (chart) | `apps/kubernetes/talos/argocd/apps/pyrra.yaml`, values in `apps/kubernetes/talos/platform/pyrra/values.yaml` |
| The SLOs and their probes | `apps/kubernetes/talos/platform/pyrra/slos/`, Argo CD app `slos` |
| The page | https://pyrra.hughboi.cc, behind Pocket ID |
| Graphs | the cluster's Prometheus computes everything; the series reach the central Prometheus through the remote write, so the central Grafana can graph them |

## The SLOs

| SLO | Target (4 weeks) | Failed checks allowed | Measured by |
|---|---|---|---|
| `gitea` | 99.5 % | about 3 h 20 min | https://gitea.hughboi.cc answers 2xx |
| `ntfy` | 99.5 % | about 3 h 20 min | https://ntfy.hughboi.cc answers 2xx |
| `immich` | 99 % | about 6 h 40 min | https://immich.hughboi.cc answers 2xx |
| `immich-2` | 99 % | about 6 h 40 min | https://immich-2.hughboi.cc answers 2xx |
| `dns` | 99.9 % | about 40 min | BIND on Athena resolves an outside name and answers for `hughboi.cc` |

Each check is a probe of the cluster's blackbox exporter every 30 s (`probes.yaml`), from the Talos network and through the same names and the edge Traefik a user goes through. The probes only measure: "service down" alerts stay with the central uptime checks outside the cluster (`apps/docker/monitoring/prometheus/uptime-targets.yaml`).

## Alerts

Pyrra writes four burn-rate alerts per SLO (`ErrorBudgetBurn`, labelled with the SLO's name): a fast burn (the budget would be gone within days) is `critical`, a slow steady one `warning`. They go from the cluster's Prometheus to the central Alertmanager like every cluster alert, so ntfy and Discord get them by severity. A short outage that the target allows raises nothing; a pattern of them does.

## Day to day

- **How is it going:** https://pyrra.hughboi.cc: each SLO's availability, its remaining error budget, and the burn-rate graph.
- **Add an SLO:** a probe in `probes.yaml` (a `service` label of its own) and a `ServiceLevelObjective` file next to the others, merge. A service with its own request metrics can use a ratio of errors to requests instead of a probe (`indicator.ratio`).
- **Change a target:** edit `target` in its file, merge. The budget is recalculated over the same four weeks.

## Check it after a merge

```sh
kubectl -n pyrra get pods
kubectl -n pyrra get servicelevelobjectives
kubectl -n pyrra get prometheusrules
```

The pod Running, five SLOs, and one PrometheusRule per SLO. The page fills within minutes; the four-week numbers mean something after a few days.
