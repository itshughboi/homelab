---
tags: [area/ansible, type/readme]
---

# unifi-poller: UniFi numbers for Prometheus

unpoller runs on the `unifi` VM, next to the controller it reads (UniFi OS Server, `ansible/playbooks/ubuntu/setup-unifi`). It logs in with the view-only account `unifi-poller`, asks the controller once a minute and serves the result on `10.10.10.13:9130`. Prometheus on the monitor VM scrapes that.

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/unifi-poller/main.yaml)
```

In Semaphore: template `unifi-poller`. Run it again after any change below; it restarts the service only when something changed, then checks that the metrics include the controller's numbers.

| | |
|---|---|
| Version | `unpoller_version`, `unpoller_url` and `unpoller_sha256` in `ansible/inventories/host_vars/unifi.yaml` |
| Password | `scripts/unifi-poller-secret.sh` (hidden prompt, tests the login, writes `network/unifi/poller-secrets.sops.yaml`); commit, merge, run the template |
| Config | `templates/up.conf.j2` here |
| On the VM | `systemctl status unpoller`; `journalctl -u unpoller -n 40`; `curl -s localhost:9130/metrics \| grep -c ^unpoller_` |

Keep in mind:

- **A binary and a systemd unit, not a container.** There is no Docker on this VM (see setup-unifi), and Ubiquiti's own Podman container is left alone.
- **The account is view-only.** unpoller could use an API key instead, but a key has the rights of the admin who made it.
- **The password is in a file of its own** (`/etc/unpoller/unifi-pass`, readable by root and the `unpoller` group), not in the config and not in the service's environment.
- **Prometheus drops a scrape that is over its limit.** The job `unifipoller` in `apps/docker/monitoring/prometheus/prometheus.yaml` has a `sample_limit` and drops the per-firewall-rule series. A new unpoller version can serve many more series than the last: after a version change, check `up{job="unifipoller"}` is 1 (alerts `ScrapeTargetDown` and `ScrapeOverSampleLimit` say so if it is not).
- **Updates are announced, not installed.** `UniFiUpdateAvailable` and `UniFiDeviceFirmwareAvailable` (`apps/docker/monitoring/prometheus/rules/unifi.yaml`) fire when an update has been waiting a day.
- **Port 9130 has no login.** Like the node exporter on 9100, it is reachable from the Management network only.
- **A new version:** the release's `linux_amd64.tar.gz` and its SHA-256 from the project's release page, both into the host vars. A download that does not match is refused.
