# daemon-config

Docker daemon defaults and the journal size on the Docker hosts (`docker` group: dock-prod,
Athena). Restarts no container.

| Setting | Why |
|---|---|
| `log-driver: json-file`, `log-opts: max-size 20m, max-file 3` | Default for containers with no `logging:` block (CI job containers, `docker run`). Every service in `apps/docker` sets its own (capped) logging |
| `live-restore: true` | Containers keep running while dockerd restarts or is upgraded |
| journald `SystemMaxUse=1G` | The default is 10% of the disk up to 4 GB (dock-prod's journal was 3.7 GB) |

It **merges** into the existing `/etc/docker/daemon.json`, so host-specific keys stay (dock-prod's
`default-address-pools`, see [Docker-Network-Pool-Incident](../../../../docs/6-docker/Docker-Network-Pool-Incident.md)),
validates the result with `dockerd --validate`, keeps a backup, then `systemctl reload docker`:
`live-restore` applies at once. The log defaults need a dockerd restart and then only apply to
containers created afterwards; the next reboot does both.

```sh
cd ansible
ansible-playbook playbooks/docker/daemon-config/main.yaml --check --diff   # see the change
ansible-playbook playbooks/docker/daemon-config/main.yaml                  # every Docker host, one at a time
```
