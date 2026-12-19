---
tags: [area/ansible, type/readme]
---

# setup-unifi: the UniFi controller VM

The UniFi controller as UniFi OS Server, on its own VM (`unifi`, 10.10.10.13, VM 113 on pve-srv-1, built by `opentofu/vms`). Ubiquiti's installer runs it as a rootless Podman container under its own user; there is no Docker on this VM and no Compose file. It replaced the stack on dock-prod on 2026-12-10 (kept in the repo, retired: `apps/docker/_sunset/unifi`).


```sh
(cd ansible && ansible-playbook playbooks/ubuntu/setup-unifi/main.yaml -l unifi)
```

In Semaphore: template `setup-unifi`. The VM itself: `scripts/tofu.sh vms apply` (or template `opentofu-apply`, folder `vms`).

| | |
|---|---|
| Web UI | `https://10.10.10.13:11443` |
| Device inform | `http://10.10.10.13:8080/inform` |
| Also used | 3478/udp (STUN), 10001/udp (discovery), 5671/tcp (the UXG's flow logs), 6789/tcp (speed test), 8444 and 8880 to 8882/tcp (guest portal), 5514/udp (syslog) |
| On the VM | `uosserver status`; `systemctl status uosserver uosserver-updater`; data in `/var/lib/uosserver` and `/home/uosserver` |

Keep in mind:

- **Watched and backed up like the other VMs.** Host metrics and the disk, memory and host-down alerts (node exporter, instance `unifi`), an uptime check on the web UI, and the whole VM in the daily PBS job with the hourly freshness check. Its logs are not shipped to Loki yet. The UniFi numbers themselves (clients, devices, traffic) come from unpoller on this VM: `ansible/playbooks/ubuntu/unifi-poller`.
- **The installer is pinned.** Its address and SHA-256 are in `ansible/inventories/host_vars/unifi.yaml`. While the checksum is empty the playbook downloads the file, prints its SHA-256 and stops without running it.
- **It installs once.** A server that is already installed is left alone. After that it updates itself, from its own settings page: this is the one service whose version is not pinned in git.
- **Never add Docker to this VM.** It takes port 8080 and the server can then report a Docker bridge address as its own, which breaks device adoption. `vm_base_docker: false` in the host vars keeps the shared base from installing it.
- **Never clone this VM.** A clone shares its remote-access tokens. A rebuild is `tofu apply` and this playbook, then a restore.
- **Day to day, a local account. Ubiquiti's cloud is the way back in.** The console is linked to the Ubiquiti account, so remote management through unifi.ui.com is on. That is deliberate: after a firewall change locks the LAN out, it is the one route that still works. Keep two-factor login on the Ubiquiti account (account.ui.com): it is now a way into the network. The controller's backups stay local, not synced to it. Recorded in `docs/5-security/Controls.md`.
- **Another way in when Traefik or DNS is down:** `ssh -L 11443:10.10.10.13:11443 athena`, then `https://localhost:11443`.
- **It updates itself, and already has.** Installed as 5.1.42, it moved to UniFi OS 6 and Network 11 during setup. Updates are set to manual in its settings page, so the next one is your click.
- **It manages a UXG, not a Cloud Gateway.** Fine for this network; worth knowing before buying a different gateway.
