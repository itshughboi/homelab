---
tags: [area/ansible, type/readme]
---

# ubuntu/update

apt dist-upgrade on the Ubuntu VMs, one host at a time, with a reboot when the upgrade asks for one.

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/update/update.yaml -l runner)
```

In Semaphore: template `ubuntu-update`, with the hosts in the run's limit field.

Keep in mind:

- It fails without a limit (`-l`). Several hosts are fine (`-l runner,monitor`); they are done one after the other, and a failure stops the rest.
- The Proxmox hosts and PBS are never touched, whatever the limit says. They are patched by `ansible/playbooks/proxmox/repos/main.yaml`.
- Athena is upgraded but not rebooted, because Semaphore, Gitea and DNS run on it. When it needs a reboot the run says so; do it from the Mac with `-e allow_athena_reboot=true`.
- It runs monthly (the 1st, 05:00 Denver) for runner, unifi, torrent, auth, dock-prod, edge and monitor, one task per host in that order (`ansible/semaphore/scheduled-jobs.tsv`). Not on the timer: Athena (Docker's upgrade would restart Semaphore in the middle of the task; patch it from the Mac), the Tailscale gateway (the way in from outside; do it from home), ns2 (not built yet).

A release upgrade (to the next LTS) is by hand: [MANUAL.md](MANUAL.md).
