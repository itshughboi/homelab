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
- It is not scheduled.

A release upgrade (to the next LTS) is by hand: [MANUAL.md](MANUAL.md).
