---
tags: [area/talos, type/readme]
reviewed: 2026-12-22
---

# Wallos

Subscription tracker (renewals, costs in one currency, reminders): https://wallos.hughboi.cc.

| | |
|---|---|
| Sign-in | Its own accounts. The first visit shows a registration page: make the account right after the first deploy (below) |
| Database | SQLite on Longhorn `wallos-db` |
| Logos | Uploaded and fetched logos: Longhorn `wallos-logos` |
| Secrets | None in git. Notification channels (ntfy, email, …) and the exchange-rate API key are entered in its settings and live in the database |

- Make the account first, then in the admin settings turn registration off. Nothing is exposed to the internet, but until then the first visitor on the LAN becomes the admin.
- Runs as the image's own `www-data` (uid 82) with no capabilities but `NET_BIND_SERVICE`, in a `restricted` namespace. The image's `startup.sh` needs root, so `start.sh` (migrations, php-fpm, nginx, scheduler) and `scheduler.sh` (the image's cron jobs as a shell loop; `crond` refuses to run without root) come from the ConfigMap `wallos-scripts`.
- The update check (`checkforupdates.php`, a call to api.github.com every 6 hours) is left out of `scheduler.sh` on purpose ([Telemetry](../../../../../docs/5-security/Telemetry.md)). The "new version" banner never shows: new versions come from Renovate.
- After an image bump, compare `scheduler.sh` with the `cronjobs` file in the image (`docker run --rm --entrypoint cat bellamy/wallos:<tag> /etc/wallos/cronjobs`) and `start.sh` with its `startup.sh`: new jobs or steps have to be added by hand.
- Logo search and the exchange-rate update call out to the internet when used: egress is open.
- Deployed by Argo CD, backed up every night with the other Longhorn volumes, restarted on another worker within about 2 minutes when a node dies: the same for every app, in [chapter 11](../../../../../docs/9-talos/11-Apps.md).
