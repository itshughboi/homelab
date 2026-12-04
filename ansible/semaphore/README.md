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

Left out on purpose: `debug-delegate`. Its playbook (`ansible/playbooks/docker/debug-delegate/`) is no longer in the repo, so the template cannot run; delete it in Semaphore. Until then the script lists it as "extra".

A new template: add an entry, open a pull request, and after the merge run `scripts/semaphore-templates.sh --apply`.

## Not in the file

Set up once by hand in Semaphore; a rebuild needs them before `--apply` works:

- **Key store:** `homelab-athena` (SSH key; the private key is on Athena).
- **Repository:** `homelab`, `ssh://git@10.10.10.8:222/hughboi/homelab.git`, branch `main`, key `homelab-athena`.
- **Inventory:** `homelab`, file `ansible/inventories/hosts.ini` from that repository.
- **Variable group:** `default` (empty).
- **API token** for the pipeline: Gitea Actions secret `SEMAPHORE_API_TOKEN`.

## Schedules

There are no schedules inside Semaphore, on purpose. Two kinds of timer exist instead:

- **`.gitea/workflows/scheduled.yaml`** starts templates on a timer through `scripts/semaphore-run.sh` (the list with each job's cadence is at the top of that file). The schedule is in git, a failed run is red in Gitea and pings ntfy, and any job can be started by hand from the Actions page.
- **systemd timers on the hosts**, installed by playbooks, for jobs that must run even when Gitea or Semaphore is down: backups, database dumps, the hourly drift check, repo-sync.

`scripts/schedules.sh` reads every timer from where it really lives and prints one table; `--write` keeps it as [docs/Schedules.md](../../docs/Schedules.md). No job goes into plain cron: a job is either in `scheduled.yaml` or a systemd timer installed by a playbook, so it is in git either way.

How a missed run is noticed:

- A job in `scheduled.yaml` that fails is red in Gitea and pings ntfy.
- A systemd job that runs and fails: `HostSystemdUnitFailed`. A timer that stopped firing: `HostTimerOverdue`, which names each timer under its cadence (both in `apps/docker/promgraftail/prometheus/rules/hosts.yaml`). `scripts/schedules.sh` ends with the timers that rule does not name yet, so a new timer cannot be forgotten quietly.
- A backup that ran but produced nothing useful: its own success timestamp (`BackupStale`, `BackupNeverReported`; in the cluster `BackupJobMissing`).

To put another playbook on a timer: a template for it in `templates.json`, `scripts/semaphore-templates.sh --apply`, and a line in the matrix of `scheduled.yaml`.
