---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# Syncthing

Syncs folders between devices: https://syncthing.hughboi.cc. No folder is set up on it (2026-12-19); the one that holds data runs on TrueNAS (`storage/truenas/apps/syncthing`).

| | |
|---|---|
| Data | Settings and synced folders: Longhorn `syncthing-data` |
| Network | Devices on the LAN reach the sync ports at `10.10.30.72` (`networkpolicy-lan.yaml`) |

- Nothing uses it: retire it, or give it a job.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
