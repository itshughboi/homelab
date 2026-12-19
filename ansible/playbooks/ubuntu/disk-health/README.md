---
tags: [area/ansible, type/readme]
---

# disk-health

SMART health check on all physical drives. The playbook targets all hosts; the scheduled run is limited to the Proxmox hosts, because a VM has no real disks to read. Catches failing drives before they fail completely.

## What it does

Installs `smartmontools` if missing, runs `smartctl -a` on every non-virtual disk, and checks:
- Overall SMART health status
- Reallocated sectors, pending sectors, uncorrectable errors
- Drive temperature (warns at 50°C, critical at 60°C)

Sends ntfy alert if any drive shows degraded status or warning signs.

## Run

```sh
scripts/semaphore-run.sh disk-health   # through Semaphore (template `disk-health`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/disk-health/main.yaml)   # by hand from the Mac
```

## Schedule

Weekly, Sunday 04:00 Denver: the scheduled-jobs timers on Athena start the Semaphore template `disk-health`, which is limited to the `proxmox` group (pve-srv-1 to 4). The list: `ansible/semaphore/scheduled-jobs.tsv`.
