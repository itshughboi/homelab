---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

Fleet disk-usage snapshot → one consolidated ntfy message.

## What it does

Answers "where are we sitting disk-wise across all nodes?" — runs `df` on every host in the inventory (the Proxmox hosts, PBS and every VM in it), then sends **one** ntfy notification to `https://ntfy.hughboi.cc/homelab` listing every real filesystem, **sorted fullest-first** so whatever needs attention is at the top. Filesystems at/over 85% get a ⚠️ marker and bump the message priority.

This is a **capacity** snapshot (how full), not a SMART/drive-health check — that's the separate [`disk-health`](../disk-health/) playbook (temperature, reallocated sectors, failing drives). Different concern, kept separate on purpose.

Motivated by an incident where Athena's root filesystem silently filled to 100% (a 3.9 GB `~/.vscode-server` cache on a 14 GB disk), which broke Gitea and a package install before anyone noticed. This gives a cheap on-demand "are we OK?" without needing the Prometheus/Alertmanager stack up.

## Usage

```sh
# by hand from the Mac, from the repo root:
(cd ansible && ansible-playbook playbooks/ubuntu/disk-usage-report/main.yaml)
```

> Uses the shared inventory `ansible/inventories/hosts.ini` — there are no per-playbook inventory files. In Semaphore you just pick that inventory from the dropdown; the `-i` flag is only for manual CLI runs.

**Semaphore:** there is no template for it in `ansible/semaphore/templates.json` and it is not in `ansible/semaphore/scheduled-jobs.tsv`, so today it only runs by hand. To add one: an entry in `templates.json` (no survey vars needed), `scripts/semaphore-templates.sh --apply`, and a line in `ansible/semaphore/scheduled-jobs.tsv` if it should run on a timer. Semaphore reaches Athena over SSH like every other host — its `homelab-athena` key must be in the Athena host's authorized_keys (see the `[mgmt]` comment in `ansible/inventories/hosts.ini`).

## Notes / limitations

- **Snapshot, not alerting.** It reports whatever's there when you run it; it does not watch continuously. For "warn me the moment a disk crosses 85% at 3am," that's a Prometheus alert rule (node_exporter exports `node_filesystem_avail_bytes`) — a better fit for continuous monitoring; the central Prometheus on the monitor VM (`apps/docker/monitoring`) has those rules. This playbook is the quick manual check, complementary to that.
- **Excludes pseudo-filesystems** (tmpfs, devtmpfs, overlay, squashfs) via `df -x` so it only reports disks that can actually fill.
- **Mount points with spaces would mis-parse** (the row is split on whitespace). None of this fleet's mounts have spaces, so it's a non-issue here — just don't assume it handles arbitrary exotic mount names.
- **`warn_at_pct`** (default 85) only controls the ⚠️ marker and message priority/title; the report always lists every filesystem regardless.
