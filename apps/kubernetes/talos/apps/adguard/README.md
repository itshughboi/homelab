---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# AdGuard Home

DNS with ad and tracker blocking for the devices that use it: `10.10.30.70`, port 53. Web page: https://adguard.hughboi.cc.

| | |
|---|---|
| Sign-in | Pocket ID in front of the web page (`sso-middleware.yaml`); behind it AdGuard's own break-glass login (`adguard-users.sops.yaml`) |
| Settings | `AdGuardHome.yaml`, all of them. Git wins: the file is copied over the running one at every start, so a change made in the web page is gone after the next restart |
| Data | Query log and statistics: Longhorn `adguard-pvc`. Losing it loses no setting |
| Network | Port 53 only on the LoadBalancer address, opened to the LAN by `networkpolicy-lan.yaml`. The web page is not on that address, so nobody gets around the sign-in |

- Change a filter list or a rewrite: edit `AdGuardHome.yaml`, merge. The ConfigMap's name carries a hash of its content, so AdGuard restarts with it by itself.
- It is not the lab's DNS server: names under `hughboi.cc` come from BIND on Athena ([DNS design](../../../../../docs/1-networking/DNS-Design.md)).
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
