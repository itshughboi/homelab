---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Homepage

The lab's start page: https://home.hughboi.cc. How to read the page, and how it got its look: [chapter 11.8](../../../../../docs/9-talos/11-Apps.md#118-homepage).

| | |
|---|---|
| Sign-in | Pocket ID (`sso-middleware.yaml`): it lists every service in the lab |
| Tiles, groups, bookmarks | `config/services.yaml`, `config/settings.yaml`, `config/bookmarks.yaml` |
| Look and the matrix panel | `config/custom.css`, `config/custom.js` |
| Secrets | `homepage-env.sops.yaml` (read-only tokens for the widgets) and `homepage-calendar.sops.yaml` |
| Copies | Two, on different workers, with a PodDisruptionBudget: the one app that doesn't go down when a node does |
| Data | None. `homepage-config` is an unused volume claim (`pvc.yaml` says how to remove it) |

- Add a tile: `config/services.yaml`, with the in-cluster address or the `*.hughboi.cc` name as `siteMonitor`. Its dot is only right if that address answers without a sign-in.
- Try a change first: `preview.sh` runs the config on its own; `candidates/` holds earlier designs.
- After an image bump, check that `custom.css` still matches Homepage's class names.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
