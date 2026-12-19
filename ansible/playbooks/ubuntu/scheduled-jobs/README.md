---
tags: [area/ansible, type/readme]
---

# scheduled-jobs: the Semaphore templates on a timer

Three systemd timers on Athena (weekly, monthly, quarterly) run `scripts/scheduled-jobs.sh`, which starts the templates listed for that cadence in [`ansible/semaphore/scheduled-jobs.tsv`](../../../semaphore/scheduled-jobs.tsv), one after another. They used to be started by Gitea Actions (`scheduled.yaml`) with a Semaphore token any pushed branch could read; now the token is merge-watch's, in SOPS, and never leaves Athena (Audit-2026-12-09 S-49).

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/scheduled-jobs/main.yaml)
```

In Semaphore: template `scheduled-jobs`. Run it again after changing a cadence's time here; a change to the job list needs nothing (the service pulls main before each run).

| | |
|---|---|
| When | weekly: Sunday 04:00 Denver; monthly: the 1st, 05:00; quarterly: 15 Jan, Apr, Jul, Oct, 10:00 (secret rotation) |
| Which jobs | `ansible/semaphore/scheduled-jobs.tsv` (cadence, template, vars) |
| Run one now | `ssh athena 'cd homelab && scripts/scheduled-jobs.sh disk-health'` or a whole cadence: `... scheduled-jobs.sh monthly`; or the template itself in Semaphore |
| Look at it | `ssh athena 'systemctl list-timers "scheduled-jobs-*"; journalctl -u "scheduled-jobs@*" --since "-7d" --no-pager \| tail -40'` |
| Failures | each failed job pings ntfy `ci`; the unit ends failed (HostSystemdUnitFailed); a timer that stops firing: HostTimerOverdue |

Keep in mind:

- **A new job:** a template in `templates.json`, `scripts/semaphore-templates.sh --apply`, a line in the list. Nothing else.
- **A quarterly job that fails halfway** leaves that login broken until it runs again: run it by name (above).
- **Missed while Athena was off:** the timers are `Persistent`, so the run happens at the next boot.
