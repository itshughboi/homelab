---
tags: [area/talos, type/decision]
reviewed: 2026-12-18
---

# 2. Talos Linux for the Kubernetes cluster

- **Status:** accepted
- **Date:** 2026-10-25

## Context

The mini PCs (pve-srv-2/3/4) were to run Kubernetes. k3s on Ubuntu VMs was designed first (`docs/_sunset/7-k3s/`), which would have meant three more general-purpose Linux hosts to patch, harden and keep from drifting. The lab's aim is that everything rebuilds from code.

## Decision

The cluster runs Talos Linux: an immutable OS with no SSH and no shell, configured entirely by API from machine configs in git (`talos/lab/`). VMs come from OpenTofu (`opentofu/talos`), the platform and apps from Argo CD (`apps/kubernetes/talos/`). k3s was never built and is retired.

## Consequences

- Nothing on a node can drift by hand; a node is replaced, not repaired. A rebuild is `tofu apply`, `bootstrap.sh` and Argo CD.
- Troubleshooting goes through `talosctl` and the Kubernetes API, never a shell: [9-talos/14](../9-talos/14-Troubleshooting.md).
- Upgrades are Talos's own image upgrades, one node at a time (`talos/lab/scripts/upgrade.sh`); automating them is Roadmap Phase 5a (tuppr).
- Apps that need hardware on one host (the Arc GPU for Jellyfin and Immich) stay outside the cluster for now.
