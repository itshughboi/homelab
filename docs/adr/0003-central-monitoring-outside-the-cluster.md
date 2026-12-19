---
tags: [area/monitoring, type/decision]
reviewed: 2026-12-18
---

# 3. Central monitoring outside the cluster

- **Status:** accepted
- **Date:** 2026-11-30 (decided), 2026-12-07 (moved to its own VM)

## Context

Two monitoring stacks existed: the Docker one (Prometheus, Grafana, Loki on dock-prod) and kube-prometheus-stack in the Talos cluster. The October plan was to keep only the cluster's. But the cluster is one of the things being watched, and an alert that depends on the cluster can't report the cluster being down.

## Decision

The one central stack (Prometheus, Alertmanager, Grafana, Loki, uptime checks) runs outside the cluster, on its own VM (`monitor`, `apps/docker/monitoring`). The cluster keeps a small Prometheus that evaluates its own rules, sends its metrics to the central one by remote write, and runs a second Alertmanager as the HA peer of the central one. A dead man's switch (healthchecks.io) notices if all of it goes quiet.

## Consequences

- With the cluster down, its alerts still reach the phone; with the monitor VM down, the cluster's Alertmanager still reaches Discord.
- One Grafana, one Loki, one place for rules; the cluster's Grafana and Loki were retired (2026-12-16).
- The monitor VM is on pve-srv-1 with the other single-purpose VMs, so losing that host still takes monitoring with it ([Roadmap](../Roadmap.md), Phase 4).
