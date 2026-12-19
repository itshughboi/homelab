---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# merge-watch

Deploys what was merged to main, once CI passed, from Athena. It replaces CI's `deploy-docker` and `apply-tailscale` jobs, so CI no longer needs a Semaphore token (Audit-2026-12 S-41).

## Why

CI used to start the deploys itself, with `SEMAPHORE_API_TOKEN` as a Gitea secret. Any branch you or `renovate-bot` push can read that secret, before review, and Semaphore runs with the age key on Athena. A token with fewer rights doesn't help: a task's variables go to Ansible as extra variables, which override everything, connection settings included. So the token leaves CI instead. Athena asks Gitea whether there is something new and green on main, and starts the tasks itself, with a token that is decrypted on Athena and sent to Semaphore over localhost only.

## What it does

A systemd timer runs `scripts/merge-watch.sh` every minute as `hughboi`. The script:

1. Fetches main into its own clone (`~/.local/state/merge-watch/repo`), over SSH with Athena's read-only deploy key (the remote of `~/homelab`, set by `ansible/playbooks/docker/repo-checkout`).
2. Compares it with the last commit it handled (`~/.local/state/merge-watch/last`). The first run only records where main is.
3. Reads CI's status for the new commit from Gitea, with the read-only token in `ansible/semaphore/gitea-read.sops.yaml` (`scripts/gitea-read-token.sh`; without that file it asks without a login). It goes on only when "CI / All checks passed (push)" is `success`. Pending: it tries again next minute. Red: nothing happens, and the range waits for the next green main, which then deploys it all.
4. Runs `scripts/deploy-on-merge.sh` and `scripts/apply-on-merge.sh` for the range, from the clone at the new commit. In live mode they start the Semaphore tasks as before, and ntfy topic `ci` says when something is live or failed. A failed deploy is not retried (as from CI); the next merge carries on.

Its own failures (Gitea or git unreachable) go to ntfy at most once an hour.

## Modes

| Mode | Set by | Does |
|---|---|---|
| live | `merge_watch_live: true` (the default since 2026-12-12) | Deploys and applies, with the token in `ansible/semaphore/merge-watch.sops.yaml` |
| plan | `-e merge_watch_live=false` | Writes what it would deploy and apply to `~/.local/state/merge-watch/plan.log`, starts nothing |

## Re-run a deploy

There is no "re-run" button any more (the manual CI workflow went with the token). To deploy a range again, point merge-watch back at the commit before it; within a minute it deploys and applies everything from there to main:

```
ssh athena 'echo <commit before the range> > ~/.local/state/merge-watch/last'
```

## Rollout (done 2026-12-12)

Plan mode ran next to CI's deploy jobs from 2026-12-08 to 2026-12-12 (#533 to #547): the plan named the same services, hosts and config applies as CI ran each time. Then the token went into SOPS, CI's `deploy-docker` and `apply-tailscale` jobs and the manual `deploy-docker.yaml` workflow were removed, and merge-watch went live. The scheduled jobs left CI as well (timers on Athena, `ansible/semaphore/scheduled-jobs.tsv`, Audit-2026-12-09 S-49), so no workflow uses a Semaphore token any more; the `SEMAPHORE_API_TOKEN` Actions secret and its token in Semaphore are deleted.

## Look at it

```
ssh athena 'systemctl list-timers merge-watch.timer; journalctl -u merge-watch --since today | tail -30'
```

```
ssh athena 'tail -40 ~/.local/state/merge-watch/plan.log'
```

Start over from main as it is now (nothing older is deployed): `ssh athena 'rm ~/.local/state/merge-watch/last'`.
