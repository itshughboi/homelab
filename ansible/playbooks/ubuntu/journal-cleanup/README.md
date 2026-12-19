---
tags: [area/ansible, type/readme]
---

# journal-cleanup

Vacuums systemd journal logs on all hosts to prevent unbounded disk growth.

## What it does

Runs `journalctl --vacuum-size=500M --vacuum-time=30d` on each host, reports freed space, and sends an ntfy summary. Safe to run at any time — does not affect running services.

## Run

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/journal-cleanup/main.yaml)   # by hand from the Mac
```

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `ansible/semaphore/scheduled-jobs.tsv`; run it by hand. Without a limit, `/var/log/journal` grows indefinitely on busy hosts. The defaults (500 MB, 30 days) keep the root disk safe on 20 GB VMs. On the Docker hosts `docker/daemon-config` also caps journald permanently (`SystemMaxUse=1G`).
