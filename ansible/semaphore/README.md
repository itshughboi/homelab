---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# Semaphore, as far as it is in git

Semaphore (on Athena, `apps/docker/semaphore`) runs the playbooks: by hand from its UI, and started by the pipeline after a merge (`scripts/deploy-on-merge.sh`, `scripts/apply-on-merge.sh`). What it runs is in this folder.

## Task templates: `templates.json`

One entry per template: its name, the playbook, where it may run, the variables it asks for. `scripts/semaphore-templates.sh` compares the file with Semaphore, `--apply` creates what is missing and updates what differs, `export` rewrites the file from Semaphore. It never deletes a template.

| Field | Meaning |
|---|---|
| `name` | The template's name. The pipeline scripts find templates by this name. |
| `playbook` | Path in this repo. |
| `inventory`, `repository`, `environment` | By name (`homelab`, `homelab`, `default` or none), not by number. |
| `arguments` | Extra `ansible-playbook` arguments, fixed for every run. |
| `limit` | Hosts the template is limited to. |
| `allow_override_limit` | Whether a task may choose the hosts itself (`sops-deploy`: the pipeline passes the host). |
| `survey_vars` | Variables a run asks for: `name`, `required`, `description`. |

Retired 2026-12-10, delete them in Semaphore by hand (the script never deletes and lists them as "extra" until then): `volume-backup`, `image-update` (playbooks in `ansible/playbooks/_sunset/`) and `proxmox-cluster-update` (playbook in `ansible/playbooks/_sunset/`, replaced by `talos/lab/scripts/host-update.sh`).

Left out on purpose: `debug-delegate`. Its playbook was removed from the repo, so the template cannot run; delete it in Semaphore. Until then the script lists it as "extra".

**Every playbook you'd run more than once is a template**, so it can be started from Semaphore or from the repo (`scripts/semaphore-run.sh TEMPLATE`, or `ansible-playbook` from the Mac). The few that can't or shouldn't be are listed with the reason in `no-template.tsv`. CI (`scripts/ci/playbooks-index.sh`) fails when a playbook is in neither file.

A new template: add an entry, open a pull request, and after the merge run `scripts/semaphore-templates.sh --apply`. A playbook that takes the host as a variable (`my_hosts`) asks for it; one meant for one host has it in `limit`; the rest let a run pick the hosts (`allow_override_limit`). A template can't ask "are you sure", so a playbook that upgrades, reboots or restarts things guards itself: it fails when the run has no limit (the assert on `ansible_limit` in `ansible/playbooks/ubuntu/update/update.yaml` and `ansible/playbooks/proxmox/repos/main.yaml`) and works through its hosts one at a time (`serial: 1`). Say DISRUPTIVE at the start of such a template's description.

## Not in the file

Set up once by hand in Semaphore; a rebuild needs them before `--apply` works:

- **Key store:** `homelab-athena` (SSH key; the private key is on Athena).
- **Repository:** `homelab`, `ssh://git@10.10.10.8:222/hughboi/homelab.git`, branch `main`, key `homelab-athena`.
- **Inventory:** `homelab`, file `ansible/inventories/hosts.ini` from that repository.
- **Variable group:** `default` (empty).
- **API token** for merge-watch and the scheduled jobs on Athena: `ansible/semaphore/merge-watch.sops.yaml` (`scripts/merge-watch-token.sh`). CI holds no Semaphore token (audit S-49).

## Schedules

There are no schedules inside Semaphore, on purpose. Two kinds of timer exist instead:

- **`ansible/semaphore/scheduled-jobs.tsv`** is the list of templates on a timer, with each job's cadence. Three timers on Athena (`ansible/playbooks/ubuntu/scheduled-jobs`) start them through `scripts/scheduled-jobs.sh` with merge-watch's token from SOPS; a failed one pings ntfy, and any job can be started by hand: `scripts/scheduled-jobs.sh <template>` on Athena, or the template in Semaphore.
- **systemd timers on the hosts**, installed by playbooks, for jobs that must run even when Gitea or Semaphore is down: backups, database dumps, the hourly drift check, repo-sync.

`scripts/schedules.sh` reads every timer from where it really lives and prints one table; `--write` keeps it as [docs/Schedules.md](../../docs/Schedules.md). No job goes into plain cron: a job is either in `scheduled-jobs.tsv` or a systemd timer installed by a playbook, so it is in git either way.

How a missed run is noticed:

- A job in `scheduled-jobs.tsv` that fails pings ntfy and leaves `scheduled-jobs@<cadence>` failed on Athena.
- A systemd job that runs and fails: `HostSystemdUnitFailed`. A timer that stopped firing: `HostTimerOverdue`, which names each timer under its cadence (both in `apps/docker/monitoring/prometheus/rules/hosts.yaml`). `scripts/schedules.sh` ends with the timers that rule does not name yet, so a new timer cannot be forgotten quietly.
- A backup that ran but produced nothing useful: its own success timestamp (`BackupStale`, `BackupNeverReported`; in the cluster `BackupJobMissing`).

To put another playbook on a timer: a template for it in `templates.json`, `scripts/semaphore-templates.sh --apply`, and a line in `scheduled-jobs.tsv`. A word `limit=HOST` in a line's vars becomes the task's host limit instead of a variable. `ubuntu-update` uses it: one line per VM, so they are patched in the order of the file, and a failure names the host (`ubuntu-update@edge`) and the others still run.
