---
tags: [area/docker, type/decision]
reviewed: 2026-12-18
---

# 4. dock-prod dissolves into single-purpose VMs

- **Status:** accepted
- **Date:** 2026-12-15
- **Supersedes:** the Roadmap's earlier plan to rebuild dock-prod as cattle (Phase 3)

## Context

dock-prod was the one VM built by hand, changed and restarted most, and everything depended on it: the proxy for every name, sign-in, the vault, notifications. One flaw there handed over all of them, and it could not be rebuilt from code.

## Decision

Apps run on Talos. What is needed to fix or rebuild Talos stays outside it as small VMs, each built by OpenTofu (`opentofu/vms`) and a setup playbook: `edge` (Traefik only, routes in a file, no Docker socket), `auth` (Pocket ID, oauth2-proxy, Vaultwarden, kept apart), `monitor` (monitoring and ntfy), `runner` (CI), next to Athena (git, automation, DNS). VMs only, no LXC. dock-prod empties into them and is retired. The order and the state: [Roadmap](../Roadmap.md), Phase 4.

## Consequences

- Every server is rebuildable from code; the last hand-built one goes away.
- The proxy, the identity provider and the vault are separate failure and compromise domains.
- More VMs to patch and watch, all through the same playbooks and alerts.
- They still share one physical host (pve-srv-1) until other hardware exists.
