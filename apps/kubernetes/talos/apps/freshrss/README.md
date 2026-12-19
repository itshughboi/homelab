---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# FreshRSS

RSS reader: https://freshrss.hughboi.cc.

| | |
|---|---|
| Sign-in | Its own accounts |
| Data | Settings, users and the SQLite databases: Longhorn `freshrss-config` |
| Refresh | Cron inside the container, at the minutes `CRON_MIN` gives in `deployment.yaml` |

- The project's own image, which runs Apache as user 33. An init container hands it files that still belong to user 1000 (from the Docker days) and does nothing once they are right.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
