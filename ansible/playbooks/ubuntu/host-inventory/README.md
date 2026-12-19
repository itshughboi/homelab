---
tags: [area/ansible, type/readme]
---

# host-inventory

Generates a markdown snapshot of every host: OS version, kernel, CPU, RAM, disk layout, uptime, IP addresses.

## What it does

Collects Ansible facts plus `lscpu`, `lsblk`, and disk usage into a structured markdown report saved to `/tmp/host-inventory-<date>.md` on the controller (inside the Semaphore container when Semaphore runs it; the monthly run (`ansible/semaphore/scheduled-jobs.tsv`) uses the template `host-inventory`). Read-only — makes no changes.

## Run

```sh
scripts/semaphore-run.sh host-inventory   # through Semaphore (template `host-inventory`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/host-inventory/main.yaml)   # by hand from the Mac
cat /tmp/host-inventory-$(date +%F).md
```

## Use cases

- Before/after hardware changes to document the diff
- Living infrastructure documentation
- Checking kernel versions across the fleet before a planned upgrade
