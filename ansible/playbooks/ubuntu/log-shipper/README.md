---
tags: [area/ansible, type/readme]
---

# log-shipper: the journal of VMs without an Alloy container

Grafana Alloy as a plain systemd service on the VMs that have no Alloy container of their own: today `unifi` and `runner` (group `log_shipper` in `ansible/inventories/hosts.ini`). It sends the host's systemd journal to Loki on the monitor VM and its own metrics to Prometheus there.

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/log-shipper/main.yaml)
```

In Semaphore: template `log-shipper`. It installs or updates Alloy, writes the config, restarts only when something changed, then checks that lines reached Loki and none were dropped.

| | |
|---|---|
| In Grafana (Explore, Loki) | `{job="journal", host="unifi"}`; one unit: `{job="journal", host="unifi", unit="unpoller.service"}` |
| Version | `alloy_version` in `ansible/inventories/group_vars/log_shipper.yaml`, in step with the `grafana/alloy` images |
| Config | `templates/config.alloy.j2` here |
| On the VM | `systemctl status alloy`; `journalctl -u alloy -n 40`; `curl -s localhost:12345/-/ready` |
| Alerts | `LogShipperSilentHost` (no metrics from a host's Alloy for 10 minutes), `LogsDropped` |

Keep in mind:

- **A new host:** add it to `log_shipper` in `hosts.ini` and its address to the Loki (3100) and Prometheus (9090) lines of `published_ports_allow` in `host_vars/monitor.yaml`, run the `published-ports-firewall` playbook on `monitor`, then this one. Without the firewall step the check at the end fails (nothing sent).
- **The journal only.** On Ubuntu everything in `/var/log/syslog` is in the journal too, so there is no second file source. On `unifi` that covers unpoller, the OS and the UniFi OS Server service; what Ubiquiti's Podman container keeps in its own files inside the container is not shipped.
- **From Grafana's apt repository, held at the pinned version.** `apt upgrade` leaves it alone; a new version is a change to `alloy_version` and a run of this playbook.
- **Listens on localhost only** (12345, the UI and metrics). Nothing is opened on the VM.
