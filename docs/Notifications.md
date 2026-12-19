---
tags: [area/monitoring, type/reference]
reviewed: 2026-12-18
---

# Notifications: what reaches you, and how

Set up 2026-10-22. One rule everywhere: **ntfy first, Discord as the second channel.**

| Channel | Role | Reaches you when |
|---|---|---|
| **ntfy** (`ntfy.hughboi.cc`, Docker on the monitor VM, routed by the edge VM) | primary: everything, with title, text and tags | your phone can reach the LAN (home Wi-Fi or Tailscale) |
| **Discord** (one webhook) | second channel: anything **warning or worse** | always (Discord is on the internet) |
| **healthchecks.io** | dead man's switch: alerts *you* when the lab stops checking in | the lab, its power or its internet is down |

Every alert's ntfy message ends with a link to its runbook: its section in [runbooks/alerts.md](runbooks/alerts.md) (what it means, what to do, the rule), generated from the rules by `scripts/alerts-doc.py`.

You'll often get the same alert in ntfy **and** Discord. That's intended: Discord is what still works off the network or when ntfy (the monitor VM) is down. Mailrise (email → push) is retired: nothing needed email any more.

```
Central Prometheus (monitor) ── rules ──┐
Talos Prometheus ── its alerts ──────────┤
                                         ▼
               Central Alertmanager (monitor)  ──┬── everything ─────────────▶ ntfy (topics below)
                                                 ├── warning / critical ─────▶ Discord
                                                 └── Watchdog every 50 s ────▶ healthchecks.io ── silence ─▶ you

Proxmox VE (both installations) ─ everything (incl. backup jobs) ─▶ ntfy /proxmox
                         └─ severity error ────────────────▶ Discord

Ansible / Semaphore (Docker hosts) ────────────────────────▶ ntfy /homelab
Ansible (Proxmox hosts: network-setup, cluster-update, …) ─▶ ntfy /homelab-provisioning
CI (Gitea Actions) ─────── a failed run, deploy, apply or scheduled job ─▶ ntfy /ci, high (tap opens the run)
                        └─ a deploy or config apply is live ────────▶ ntfy /ci (tap opens the PR)
PBS ─────────────────────── everything but successful prunes ─▶ ntfy /pbs
                         └─ severity error ────────────────▶ Discord
Backups (backup-report) ── failure, instantly ─────────────▶ ntfy /<app> (vaultwarden, paperless, gitea, …)
                        └─ failed / stale / missing ──────▶ Alertmanager → ntfy /<app> (urgent) + Discord,
                                                           repeated every 6 h until fixed
```

## Topics to subscribe to

**ci, homelab, homelab-provisioning, pbs, proxmox, talos-alerts, backups** and one per backed-up app: **vaultwarden, pocket-id, restic, gitea, semaphore, bind9** (the apps that moved to Talos are backed up by Longhorn and report through the cluster's alerts, not a topic of their own). Nothing sends to alertmanager, apprise, change-detection, diun, mailrise, test, uptime-kuma or watchtower any more.

**Every device at once:** sign in to the ntfy web app (`https://ntfy.hughboi.cc`, Account) and your subscriptions are stored on the server and follow you to any browser. One-time setup: `docker exec -it ntfy ntfy user add --role=admin hughboi` on the monitor VM (password in Vaultwarden). The iPhone app keeps its own list. Publishing needs a sender token: each sender has its own (apps/docker/ntfy/senders.tsv, `scripts/ntfy-senders.sh`).

## Backups: one standard

Every backup job calls `backup-report <name> ok|fail <max_age_seconds>` (`ansible/files/backup-report`), which:

1. writes `homelab_backup_*{backup="<name>"}` metrics for node_exporter's textfile collector, and
2. on failure, sends an urgent ntfy to the app's topic straight away.

The central Prometheus (`apps/docker/monitoring/prometheus/rules/backups.yaml`) turns those into `BackupFailed`, `BackupStale` (no success within max_age) and `BackupNeverReported` (metrics gone). All are critical and go to the app's ntfy topic (urgent) and Discord, **repeating every 6 hours until resolved**. Adding a backup: call backup-report, add a route in `alertmanager.yaml` if it needs its own topic, and add its name to `BackupNeverReported`.

## Senders

### Central Alertmanager (all metric alerts), on the monitor VM
Since 2026-10-22 the alerting brain sits **outside the cluster** (`apps/docker/monitoring`, on the monitor VM 10.10.10.12 since 2026-12-07; on dock-prod before): `alertmanager/alertmanager.yaml`, rules in `prometheus/rules/` (heartbeat, hosts incl. the Talos nodes, uptime checks and certificate expiry, "cluster stopped sending metrics", backups, containers, Proxmox, log shipping, config drift). The Talos cluster's Prometheus still evaluates its own Kubernetes rules but sends the alerts here, and pushes all its metrics here (remote write).

**HA pair since 2026-11-07:** the cluster runs a second Alertmanager again, with the **same** `alertmanager.yaml` (Secret `alertmanager-config`, built from that file). Both Prometheuses send to both Alertmanagers (the central `alertmanager:9093` + the cluster's `10.10.30.74:9093`), and the two gossip on port 9094 over mutual TLS (silences, notification log): one notification while both are up, still one when either is down. With the monitor VM or the edge VM down, ntfy is unreachable, so Discord and healthchecks.io are what reach you. Only the monitor VM may reach the cluster side's address (`loadBalancerSourceRanges` on the Service `alertmanager-peer`): it has no login of its own. Check the pair: Alertmanager UI → *Status* → *Cluster* shows 2 peers (the UI asks for the Pocket ID login). Gotchas from setting it up: Talos -> the central Alertmanager (10.10.10.12) needs 9094 TCP in UniFi (a timeout on join = firewall; UDP is unused since the gossip went to TLS); and both sides need the same `--cluster.label` (the Prometheus Operator sets `monitoring/kube-prometheus-stack-alertmanager` on the Talos side; without it on the central one, each side drops the other: `EOF` / `connection reset by peer` on join). Receivers:

| Receiver | Gets | Goes to |
|---|---|---|
| `ntfy` | info and anything unmatched | ntfy `talos-alerts`, title `⚠️ AlertName` while firing and `✅ resolved: AlertName` once it clears, one line per alert (cluster alerts end with their namespace and pod) |
| `ntfy-and-discord` | `severity` warning or critical | ntfy `talos-alerts` (priority high, title `🚨 AlertName`, `✅ resolved: AlertName` once it clears) **and** Discord |
| `deadmanswitch` | the always-firing `Watchdog` | healthchecks.io ping (URL in the SOPS secret `alertmanager-receivers`) |
| `null` | `InfoInhibitor` | nowhere (it only mutes info alerts) |

Watchdog: the central heartbeat goes to healthchecks.io; the cluster's own Watchdog is dropped (`cluster="talos"` → null). If the cluster dies, `TalosMetricsMissing`, `HostDown` for its nodes and the "Talos platform" uptime checks fire **from outside it**. Every uptime check (`EndpointDown`, critical) includes ntfy itself, so "ntfy is down" reaches you on Discord. Check routing without sending anything:
```bash
amtool config routes test --config.file=<rendered config> severity=warning alertname=X   # -> ntfy-and-discord
```

History: the first Docker Alertmanager sent everything three times (Mailrise → Discord + ntfy, plus ntfy as raw JSON) and was retired (`apps/docker/_sunset/promgraftail-alertmanager/`); for a day the Talos Alertmanager did all routing. Then the routing moved back out of the cluster, rebuilt on the policy above: alerting shouldn't depend on the thing it watches.

### Proxmox VE and PBS: in git
*Datacenter → Notifications*, the same on pve-srv-1 and on the mini-PC cluster since 2026-11-30. The settings are a file in git, `ansible/playbooks/proxmox/notifications/files/notifications.cfg`, written to `/etc/pve/notifications.cfg` by the playbook `ansible/playbooks/proxmox/notifications` (Semaphore template `proxmox-notifications`); it also turns the built-in mail to root off. The one secret, the Discord webhook's id and token, is not in git: pve-srv-1 holds it in `/etc/pve/priv/notifications.cfg` and the playbook copies it to the cluster and to PBS. (Backup of the version before 2026-10-22 on pve-srv-1: `/root/notifications.cfg.bak-2026-10-22`.)

| Item | Setting |
|---|---|
| Target `Ntfy` (webhook) | POST `https://ntfy.hughboi.cc/proxmox`; header `Title: {{ title }}`, `Tags: proxmox,{{ severity }}`; body `{{ message }}` |
| Target `Discord` (webhook) | POST `https://discord.com/api/webhooks/{{ secrets.id }}/{{ secrets.token }}`, JSON embed (title + message); `id`/`token` are Proxmox secrets |
| Matcher `default-matcher` | everything → `Ntfy` |
| Matcher `errors-to-discord` | severity `error` → `Discord` |
| Backup jobs | notification mode **notification system** (all three jobs), so their results use the matchers above |

Before 2026-10-22: the ntfy webhook had **no body** (empty notifications), every event also went through Mailrise to Discord + ntfy (three copies), and the backup jobs used the old email mode with no mail relay: their reports sat in postfix's queue and were **never delivered**.

**Rebuild:** run the playbook (`cd ansible && ansible-playbook playbooks/proxmox/notifications/main.yaml`). After a rebuild of pve-srv-1 itself, first add the Discord target with its two secrets once in the UI (step 2 below), because the playbook reads them from there. The steps by hand, for reference (Datacenter → Notifications → Notification Targets → Add → Webhook):
1. `Ntfy`: Method POST, URL `https://ntfy.hughboi.cc/proxmox`, Headers `Title` = `{{ title }}`, `Tags` = `proxmox,{{ severity }}`, Body `{{ message }}`. *Test* → it shows up in ntfy with text.
2. `Discord`: Method POST, URL `https://discord.com/api/webhooks/{{ secrets.id }}/{{ secrets.token }}`, Secrets `id` and `token` (the two parts of the Discord webhook URL after `/webhooks/`), Header `Content-Type` = `application/json`, Body `{"username":"Proxmox","embeds":[{"title":{{ json title }},"description":{{ json message }},"color":15158332}]}`.
3. Matchers: `default-matcher` → target `Ntfy`; new `errors-to-discord`: match severity `error`, target `Discord`.
4. Each backup job → *Edit → Notification mode: Notification system* (no email address).

**PBS** gets the same from the last play of that playbook (`files/pbs-notifications.cfg`, since 2026-11-30): everything except successful prune jobs goes to ntfy `/pbs` with its real title and text, errors also to Discord. For Discord only, the same works for **TrueNAS** by hand (Alert Services → Slack, URL = the Discord webhook URL + `/slack`).

### Everything else
- **Ansible playbooks** (run by Semaphore): `curl` to `ntfy.hughboi.cc/homelab` (`ntfy_url` var); playbooks on the Proxmox hosts use `/homelab-provisioning` (`group_vars/proxmox.yaml`).
- **CI:** the *Notify on Failure* job posts to `/ci` with a *Click* link to the run (`https://gitea.hughboi.cc/...`; it used to be `http://gitea:3000`, which only the runner can open). A failed deploy, a failed apply of the Tailscale or DNS files and a failed scheduled job (`ansible/semaphore/scheduled-jobs.tsv`, from Athena) post to `/ci` the same way.
- **Deploys:** every merge that deploys something (Docker services, the docs site, or the Tailscale, DNS, UniFi and Proxmox job files) ends with a notice on `/ci` naming the PR and who merged it, Renovate's automerges included (`scripts/ci/notify-deploy.sh`). Successes come at normal priority, failures at high, so one topic holds everything CI does. Merges that deploy nothing send nothing: playbooks are run by hand from Semaphore, never on merge.
- **Backups:** `backup-report` posts failures to the app's own topic (see "Backups: one standard").
- **healthchecks.io:** the Watchdog ping and the Pocket ID snapshot ping. Its own notification settings (which channels it uses when a check goes silent) live in the healthchecks.io account; make sure Discord **and** email are both on there, since it's the one that speaks when nothing else can.

## ntfy

`apps/docker/ntfy/server.yaml`:
- **Message cache on disk** (`cache-file`, 48 h): missed messages are still there after a restart. See them in the app's topic list or at `https://ntfy.hughboi.cc/<topic>` in a browser (on the LAN or Tailscale). Before, messages lived only in memory.
- **`upstream-base-url: https://ntfy.sh`**: iOS can't keep a connection to a self-hosted server, so ntfy asks ntfy.sh to wake the phone; the app then fetches the message from `ntfy.hughboi.cc`.

### Why some notifications arrive empty
That fetch is the catch: `ntfy.hughboi.cc` only exists on the LAN/Tailscale (no public DNS). When the phone gets the wake-up but can't reach the server at that moment (off Wi-Fi with Tailscale disconnected), iOS shows the notification **without its text**. The messages themselves are fine (checked 2026-10-22: every cached message had a title/body).

Ways to fix it, from least to most change:
1. **Tailscale on the phone with VPN On Demand** (Tailscale app → Settings → VPN On Demand → always), so the fetch works anywhere. Nothing changes in the lab.
2. **Rely on Discord off the network** (already true for warnings and worse). Empty ntfy pings then only mean "something info-level happened; look later" and the cache keeps it 48 h.
3. **Publish ntfy on the internet** (Cloudflare Tunnel or Tailscale Funnel) with ntfy auth turned on (`auth-default-access: deny-all`, a user/token for the phone and for each publisher). Fixes it completely, but puts a login-protected service on the internet. Not done; decide first.

## Topics

| Topic | From |
|---|---|
| `talos-alerts` | Central Alertmanager (non-backup alerts) |
| `proxmox` | Proxmox VE, both installations (incl. backup jobs) + alerts for the Proxmox host-config backups (`pve-config-*`) |
| `homelab` | Ansible playbooks |
| `ci` | Everything CI does: failures (high priority) of CI checks on PRs and merges, deploys, config applies and scheduled jobs, and a notice when a deploy or config apply is live |
| `homelab-provisioning` | Ansible playbooks on the Proxmox hosts |
| `pbs` | PBS (its own notifications) + PBS freshness alerts |
| `<app>` (vaultwarden, paperless, gitea, …) | That app's backup failures, instantly and from Alertmanager |
| `backups` | Backups without their own topic (e.g. the SQLite sweep) |

Publishing needs a sender token (one write-only ntfy user per sender, apps/docker/ntfy/senders.tsv); nothing public reaches ntfy either way.
