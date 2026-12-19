---
tags: [area/ansible, type/readme]
---

# lynis-scan

Full CIS-style security hardening audit via [Lynis](https://cisofy.com/lynis/). Produces a hardening score (0–100) with categorized findings.

## What it does

Installs Lynis, runs a full system audit on each host, and reports the hardening index score plus specific findings by severity (warning, suggestion). Alerts via ntfy if any host scores below the warning threshold (default: 65). Read-only — makes no changes.

## Run

```sh
scripts/semaphore-run.sh lynis-scan   # through Semaphore (template `lynis-scan`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/lynis-scan/main.yaml)   # by hand from the Mac
```

## Schedule

Monthly, on the 1st (the scheduled-jobs timers on Athena start the Semaphore template `lynis-scan`), or by hand after major infrastructure changes. Much deeper than individual SSH/user/port checks — covers kernel hardening, authentication, package management, file permissions, active services, and more.

## Thresholds

| Score | Status |
|---|---|
| ≥ 65 | OK |
| 50–64 | Warning |
| < 50 | Critical (ntfy urgent) |

A fresh Ubuntu server with the hardening playbook applied typically scores 70–80 (that playbook is retired: `ansible/playbooks/_sunset/ubuntu-hardening`; `ubuntu/ssh-baseline` replaced its SSH part). Aim to keep it above 65.
