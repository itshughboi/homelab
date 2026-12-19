---
tags: [area/ansible, type/readme]
---

# audit-listening-ports

Audits TCP/UDP ports listening on non-loopback interfaces across all hosts and flags anything unexpected.

## What it does

Uses `ss` to list all listening sockets, filters to non-loopback addresses, and compares against an expected allowlist. Anything not in the list gets flagged in the report. Read-only — makes no changes.

## Run

```sh
scripts/semaphore-run.sh audit-listening-ports   # through Semaphore (template `audit-listening-ports`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/audit-listening-ports/main.yaml)   # by hand from the Mac
```

## Expected ports (default allowlist)

`22` (SSH), `80/443` (Traefik), `8006` (Proxmox UI), `5201` (iperf3), `53` (DNS), `67/68` (DHCP), `123` (NTP), `8080` (cAdvisor)

Edit `expected_ports` in vars to match your environment before running against all hosts.

## Schedule

Monthly, on the 1st (the scheduled-jobs timers on Athena start the Semaphore template `audit-listening-ports`), or by hand after any infrastructure change that could expose new services.
