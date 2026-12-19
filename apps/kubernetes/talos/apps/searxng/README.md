---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# SearXNG

Private web search: https://search.hughboi.cc. Homepage's search uses it too.

| | |
|---|---|
| Sign-in | None: it answers anyone on the LAN or Tailscale, and keeps no accounts |
| Settings | `settings.yml` on Longhorn `searxng-config`. The one app here whose settings are not in git: a gap |

- The old pod must let go of the volume before the new one starts (`strategy: Recreate`).
- `enableServiceLinks: false` is needed: Kubernetes would set `SEARXNG_PORT=tcp://…`, which SearXNG reads as its port and crashes on.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
