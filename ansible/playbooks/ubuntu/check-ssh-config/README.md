---
tags: [area/ansible, type/readme]
---

# check-ssh-config

Audits SSH daemon configuration across all hosts and fails the play if critical misconfigurations are found.

## What it does

Checks that hardening settings are in place:
- `PasswordAuthentication no`
- `PermitRootLogin no` (on the Proxmox hosts: `without-password`, root by key only)
- `PubkeyAuthentication yes`
- Login grace time and idle timeout configured
- Only expected public keys in `authorized_keys`

Fails (does not continue) if critical issues are found — this is intentional so Semaphore alerts you.

## Run

```sh
scripts/semaphore-run.sh check-ssh-config   # through Semaphore (template `check-ssh-config`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/check-ssh-config/main.yaml)   # by hand from the Mac
```

## Schedule

Monthly, on the 1st (the scheduled-jobs timers on Athena start the Semaphore template `check-ssh-config`). The settings it checks are put in place by `ubuntu/ssh-baseline`, which is re-applied weekly (the old hardening playbook is retired).
