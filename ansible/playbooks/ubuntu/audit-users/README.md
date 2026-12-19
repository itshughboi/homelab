---
tags: [area/ansible, type/readme]
---

# audit-users

User and privilege audit across all hosts. Reports sudo-capable users, passwordless accounts, recently created/modified accounts, and SSH authorized keys.

## What it does

- Lists all users with sudo access and flags any not in `expected_sudo_users`
- Reports accounts with no password set
- Finds accounts created or modified in the last 30 days
- Dumps `authorized_keys` for all users so you can verify no unexpected keys exist

Read-only — makes no changes.

## Run

```sh
scripts/semaphore-run.sh audit-users   # through Semaphore (template `audit-users`), from the repo root
(cd ansible && ansible-playbook playbooks/ubuntu/audit-users/main.yaml)   # by hand from the Mac
```

## Schedule

Monthly, on the 1st, as a standing security check (the scheduled-jobs timers on Athena start the Semaphore template `audit-users`). Run immediately if you suspect unauthorized access.
