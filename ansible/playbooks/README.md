---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# Playbooks

Index of every live playbook, generated from the files themselves (2026-10-22). Retired ones are in [`_sunset/`](_sunset/) with a note on why. **Kinds:** *report* only reads and reports (safe any time); *config* changes a host towards a known state (safe to re-run, `--check --diff` first); **DEPLOY** changes running services; **DISRUPTIVE** reboots, snapshots or rewires something.

**Tested** = what ran on 2026-10-22 against pve-srv-1, dock-prod and Athena: *real* = for real, *check* = `--check` dry run, *syntax* = `--syntax-check` only (deploys and disruptive ones, plus anything whose hosts don't exist yet). CI syntax-checks every playbook a PR touches, and fails if a playbook has no row here or a row points at a playbook that is gone (`scripts/ci/playbooks-index.sh`).

Run any of them the same way (inventory, key and shared variables come from `ansible.cfg` and `inventories/`):

```bash
cd ansible
ansible-playbook playbooks/<path> --check --diff      # preview
ansible-playbook playbooks/<path> -l dock-prod        # one host
```

Every playbook is also a Semaphore template (`../semaphore/templates.json`), except the few in `../semaphore/no-template.tsv`; start one from Semaphore's UI or from the repo root with `scripts/semaphore-run.sh TEMPLATE`. The templates on a timer are listed in `ansible/semaphore/scheduled-jobs.tsv` (started by the scheduled-jobs timers on Athena).


## backup

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`backup/host-backups/main.yaml`](backup/host-backups/main.yaml) | `athena`, `proxmox` | config | Athena dumps (Gitea, Semaphore, BIND), age-encrypted and pushed write-only to dock-prod for restic; Proxmox host config to PBS, encrypted on the host (keys: `scripts/pbs-host-key.sh`), plus a local age copy (pve-srv-1's also on pve-srv-2) | ✅ applied to athena, pve-srv-1/2/3 (2026-10-25) |
| [`backup/pbs-certificate/main.yaml`](backup/pbs-certificate/main.yaml) | `backup_servers`, `proxmox` | config | PBS's own Let's Encrypt certificate for `pbs.hughboi.cc`; the Proxmox storages reach PBS by name, without a pinned fingerprint. | new 2026-11-30 |
| [`backup/repo-mirror-check/main.yaml`](backup/repo-mirror-check/main.yaml) | `mgmt` | config | Every 6 h on Athena: the private GitHub copy of the repo is current and still private, reported like a backup (`repo-mirror`) | syntax only; the script against fake repos |
| [`backup/pbs-sso/main.yaml`](backup/pbs-sso/main.yaml) | `backup_servers`, `mgmt` | config | Pocket ID login on PBS: the OIDC client in Pocket ID, the realm `Pocket` on PBS (the login screen's default), the admin user. API key from SOPS (`proxmox/baseline-secrets.sops.yaml`). Quarterly with `rotate=true` (secret rotation, `ansible/semaphore/scheduled-jobs.tsv`). | new 2026-11-30 |
| [`backup/pbs-freshness/main.yaml`](backup/pbs-freshness/main.yaml) | `pve-srv-1`, `pve-srv-2` | config | Hourly: newest PBS snapshot per VM → metrics, so stale VM backups alert | ✅ applied (2026-10-25) |
| [`backup/pbs-restore-drill/main.yaml`](backup/pbs-restore-drill/main.yaml) | `pve-srv-1` | config | Weekly: restore the newest PBS backup of one VM (Athena) to scratch VM 9900, boot it with the network unplugged, wait for the guest agent, delete it; reports as `restore-drill-pbs`. | not run yet |
| [`backup/restore-canary/main.yaml`](backup/restore-canary/main.yaml) | `dock-prod` | config | Weekly: the newest dumps back from restic (`--verify`), compared with the copies on disk, every Postgres dump loaded into a throwaway container of the live image, every SQLite copy integrity-checked; reports as `restore-canary-dock-prod` (#490) | new 2026-12-17 |


## docker

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`docker/bind9-secondary-deploy/main.yaml`](docker/bind9-secondary-deploy/main.yaml) | `ns2` | DEPLOY | The secondary BIND on ns2 (the Le Potato): Unbound from Ubuntu's package, BIND's config and zone-transfer key, the zone copies, then checks against Athena. Semaphore only (decrypts the key). | new 2026-12-17, syntax only |
| [`docker/bind9-deploy/main.yaml`](docker/bind9-deploy/main.yaml) | `athena` | DEPLOY | Deploy BIND9 on Athena from git (apps/docker/bind9: named.conf*, compose.yaml), tested in a | syntax only |
| [`docker/dns-records/main.yaml`](docker/dns-records/main.yaml) | `mgmt` | config | The static DNS records of `hughboi.cc` from `network/dns/hughboi.cc.tsv`: compare with the live zone, apply as one signed update with `-e apply=true`. | new 2026-11-30 |
| [`docker/ci-cleanup/main.yaml`](docker/ci-cleanup/main.yaml) | `runners`, `athena` | config | Weekly Docker cleanup on the CI host (the runner VM): unused images and build cache older than 7 days, leftover unnamed volumes. Takes the old timer off Athena (CI host until 2026-12-03). | ✅ real on runner (2026-12-03) |
| [`docker/gitea-runner/main.yaml`](docker/gitea-runner/main.yaml) | `runners` | config | The Gitea Actions runner on the runner VM (`apps/docker/gitea-runner` into `/srv/gitea-runner`): copies the stack, decrypts the registration token on the controller, starts it, removes the token file, checks it runs and registered. From Semaphore (template `gitea-runner`); never on merge. | new 2026-12-03 |
| [`docker/compose-control/main.yaml`](docker/compose-control/main.yaml) | `docker` | DEPLOY | Stop (or tear down) a Docker Compose service on a remote host from Semaphore — | syntax only |
| [`docker/compose-health/main.yaml`](docker/compose-health/main.yaml) | `docker` | report | Docker Compose fleet health check. | ✅ real |
| [`docker/daemon-config/main.yaml`](docker/daemon-config/main.yaml) | `docker`, `runners` | config | Docker daemon defaults and journald size on the Docker hosts and the runner VM, without restarting containers. | ✅ check (no changes) |
| [`docker/nugs-ntfy/main.yaml`](docker/nugs-ntfy/main.yaml) | `dock-prod` | config | nugs-downloader's own ntfy token (sender `nugs`) into `/etc/nugs/ntfy.env`; restarts `nugs-api` when it changed, running downloads carry on. After adding or rotating the sender. | new 2026-12-19 |
| [`docker/nugs-api-lan/main.yaml`](docker/nugs-api-lan/main.yaml) | `dock-prod` | config | A LAN address (10.10.10.10:8765) for nugs-api, forwarding to its Docker-bridge address, so the edge's route `nugs-api.hughboi.cc` can reach it for the Talos music app. Temporary, until the nugs app moves to the torrent VM. | new |
| [`docker/db-dumps/main.yaml`](docker/db-dumps/main.yaml) | `dock-prod` | config | Nightly consistent dumps before restic: Postgres/MariaDB/MySQL/Mongo, Paperless export, named volumes, every SQLite db; per-app alerts | ✅ applied, all 12 apps ok (2026-10-25) |
| [`docker/image-audit/main.yaml`](docker/image-audit/main.yaml) | `docker` | report | Docker image audit — finds containers running on :latest, untagged, or very old images. | ✅ real |
| [`docker/ci-image/main.yaml`](docker/ci-image/main.yaml) | `athena` | DEPLOY | Build the Ansible Lint job's CI image (`.gitea/images/ansible`: ansible-lint and the collections preinstalled) on Athena from main and push it to Gitea's registry, `:commit` and `:latest`. After a merge that changes it (apply-on-merge) and weekly. | new 2026-12-17 |
| [`docker/setbook-image/main.yaml`](docker/setbook-image/main.yaml) | `athena` | DEPLOY | Build the setbook image (apps/setbook) on Athena from main and push it to Gitea's registry, `:commit` and `:latest`; the token from SOPS, on stdin. | new 2026-12-16 |
| [`docker/liftr-image/main.yaml`](docker/liftr-image/main.yaml) | `athena` | DEPLOY | Build the liftr image (apps/liftr) on Athena from main and push it to Gitea's registry, `:commit` and `:latest`; setbook-image's registry token |
| [`docker/image-prune/main.yaml`](docker/image-prune/main.yaml) | `docker` | config | Reclaim disk space from Docker images, safely: only removes images that are | ✅ check |
| [`docker/host-settings/main.yaml`](docker/host-settings/main.yaml) | `dock-prod` | config | dock-prod's host-level settings the containers depend on: Intel Arc modprobe options and VA-API packages, kernel settings in `/etc/sysctl.d`, systemd-resolved's stub listener off. A changed modprobe file needs a reboot; the playbook does not reboot. | not recorded here |
| [`docker/install-docker.yaml`](docker/install-docker.yaml) | `my_hosts` (chosen per run) | config | Docker Engine from Docker's apt repository, on a host that has none (the setup playbooks do this for the VMs built here). | syntax only |
| [`docker/nfs-mounts/main.yaml`](docker/nfs-mounts/main.yaml) | `docker` | config | The NFS mounts of the Docker hosts from one list (`mounts.yaml`): writes them into `/etc/fstab` as a marked block, mounts what is missing, reports what does not match | not recorded here |
| [`docker/pocket-id-backup/main.yaml`](docker/pocket-id-backup/main.yaml) | `athena`, `dock-prod` | config | Pocket ID snapshots: dock-prod → Athena every 15 minutes, checked and test-restored daily. | ✅ check |
| [`docker/postgres-maintenance/main.yaml`](docker/postgres-maintenance/main.yaml) | `docker` | config | PostgreSQL maintenance sweep across all Postgres containers. | ✅ check |
| [`docker/repo-checkout/main.yaml`](docker/repo-checkout/main.yaml) | `docker` (hosts with `repo_checkout_managed`) | config | `~hughboi/homelab` with a read-only Gitea deploy key made on the host (added through the API from the Mac): fetch only, no token on the host. Every Docker host; the deploys, repo-sync, merge-watch and the image builds fetch through the remote it sets. | new 2026-12-04 |
| [`docker/published-ports-firewall/main.yaml`](docker/published-ports-firewall/main.yaml) | `docker` (only hosts with `published_ports_allow`: monitor, edge, auth) | config | Which sources may reach the ports containers publish (DOCKER-USER chain, default deny, drops logged), from `host_vars`. Also part of `ubuntu/setup-monitor`. | new 2026-12-08 |
| [`docker/repo-sync/main.yaml`](docker/repo-sync/main.yaml) | `docker` | config | Keep ~/homelab on each Docker host fast-forwarded to Gitea main (timer, every 15 min; fails loudly instead of going stale) | ✅ applied to dock-prod, athena |
| [`docker/sops-deploy/main.yaml`](docker/sops-deploy/main.yaml) | `docker` | DEPLOY | Deploy a Docker Compose service on a remote host, with SOPS-encrypted secrets | syntax only |
| [`docker/synology-mount/main.yaml`](docker/synology-mount/main.yaml) | `dock-prod` | config | The Synology "jellyfin" share on dock-prod (issue #138): credentials in a root-only file, mounted | ✅ check (no changes) |

## network-tests

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`network-tests/arp-table/main.yaml`](network-tests/arp-table/main.yaml) | `all` | report | ARP / neighbor table audit. | ✅ check |
| [`network-tests/bandwidth/main.yaml`](network-tests/bandwidth/main.yaml) | `iperf_server`, `iperf_clients` | report | iperf3 bandwidth test | syntax (fixed server address) |
| [`network-tests/connectivity-matrix/main.yaml`](network-tests/connectivity-matrix/main.yaml) | `all` | report | Full-mesh connectivity matrix. | ✅ real (fixed) |
| [`network-tests/interface-stats/main.yaml`](network-tests/interface-stats/main.yaml) | `all` | report | NIC interface statistics audit. | ✅ check |
| [`network-tests/latency-jitter/main.yaml`](network-tests/latency-jitter/main.yaml) | `all` | report | Latency, jitter, and packet loss test using ping and hping3. | ✅ check |
| [`network-tests/mtu-discovery/main.yaml`](network-tests/mtu-discovery/main.yaml) | `all` | report | Path MTU discovery. | ✅ real |
| [`network-tests/port-scan/main.yaml`](network-tests/port-scan/main.yaml) | `all` | report | Port reachability scan using nmap. | ✅ check |
| [`network-tests/traceroute/main.yaml`](network-tests/traceroute/main.yaml) | `all` | report | Traceroute path analysis — maps the path to each target with per-hop RTT. | ✅ check |

## proxmox

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`proxmox/certificates/main.yaml`](proxmox/certificates/main.yaml) | `pve-srv-1`, `pve-srv-2`, `pve` | config | Let's Encrypt certificate for each Proxmox host's web UI: ACME account and Cloudflare DNS plugin per installation (token from SOPS), an order where none is valid for 20 more days. Replaced the retired script pve-acme.sh. | not run yet |
| [`proxmox/pbs-storage/main.yaml`](proxmox/pbs-storage/main.yaml) | `pve-srv-1`, `pve-srv-2`, `backup_servers`, `mgmt` | config | Each Proxmox installation's own backup-only PBS user and token, and its storage `pbs` by name, with every backup encrypted on the host (the installation's key from SOPS); a new token only where needed or with `rotate=true` (quarterly, secret rotation). Replaced the retired script pve-pbs-storage.sh. | run 2026-12-01 |
| [`proxmox/sso/main.yaml`](proxmox/sso/main.yaml) | `pve-srv-1`, `pve-srv-2`, `mgmt` | config | Pocket ID login (realm `Pocket`) on both Proxmox installations: the OIDC client and its callback addresses, the realm (a new secret only when needed, then on both; the login screen's default), the users and their roles; a new secret quarterly with `rotate=true` (secret rotation). Replaced the retired script pve-sso.sh. | run 2026-12-01 |
| [`proxmox/jobs-apply/main.yaml`](proxmox/jobs-apply/main.yaml) | `pve-srv-1`, `pve-srv-2`, `backup_servers` | config | Applies `proxmox/backup-jobs.json` or `pbs-jobs.json` from main on the hosts and checks the live jobs match; started by the pipeline after a merge. | not run yet |
| [`proxmox/automation-key/main.yaml`](proxmox/automation-key/main.yaml) | `proxmox`, `backup_servers` | config | Semaphore's SSH key on the Proxmox hosts and PBS only works from Athena (`from=` in root's authorized_keys). | new 2026-11-30 |
| [`proxmox/notifications/main.yaml`](proxmox/notifications/main.yaml) | `pve-srv-1`, `pve-srv-2`, `backup_servers` | config | Proxmox notifications, the same on both installations: ntfy for everything, Discord for errors. A last play does the same for PBS. | new 2026-11-30 |
| [`proxmox/thermal/main.yaml`](proxmox/thermal/main.yaml) | `proxmox` | config | Heat on the Proxmox hosts: CPU boost off on the hosts in `cpu_boost_off_hosts` (all four today), and the `drivetemp` module so SATA drives report their temperature. Ends with a report of every temperature sensor. | not recorded here |
| [`proxmox/ui-port-443/main.yaml`](proxmox/ui-port-443/main.yaml) | `proxmox`, `backup_servers` | config | The web interface also answers on port 443: each host forwards it to 8006 / 8007 itself. | new 2026-11-30 |
| [`proxmox/no-nag/main.yaml`](proxmox/no-nag/main.yaml) | `proxmox`, `backup_servers` | config | No "No valid subscription" pop-up at login: a small script patches the web interface, and an apt hook runs it again after every package change (updates put the pop-up back). Fails loudly if Proxmox changes the code it patches. | new 2026-12-03 |
| [`proxmox/network-setup/main.yaml`](proxmox/network-setup/main.yaml) | `proxmox:!pve-srv-1` | DISRUPTIVE | Proxmox network setup — configures /etc/network/interfaces on a freshly installed | syntax only |
| [`proxmox/repos/main.yaml`](proxmox/repos/main.yaml) | `proxmox` | DISRUPTIVE | No-subscription repo (deb822, trixie), enterprise repos off, full upgrade; reboots only with `-e pve_reboot=true` and never pve-srv-1 by accident. Replaces `proxmox-node-setup` (retired) | check on pve-srv-4 (2026-11-07) |
| [`proxmox/node-exporter/main.yaml`](proxmox/node-exporter/main.yaml) | `proxmox` | config | Prometheus node exporter on the Proxmox hosts (central monitoring watches the hypervisor) | ✅ applied to pve-srv-1 |
| [`proxmox/tailscale/main.yaml`](proxmox/tailscale/main.yaml) | `proxmox` | config | Tailscale on every Proxmox host (break-glass access; no routes, no Tailscale DNS); fixes pve-srv-1's dead repo line. Hosts not yet joined join unattended with the Tailscale OAuth client (`tailscale-oauth.sops.yaml`, tag:proxmox, no key expiry) or `TS_AUTHKEY=` | check on pve-srv-1/2/3 (2026-10-25) |
| [`proxmox/root-password/main.yaml`](proxmox/root-password/main.yaml) | `proxmox` | config | Change root's password on the Proxmox hosts **and** the encrypted install password (`bootstrap/answers/root-password-hash.age`) from one hidden prompt. Runbook: docs/2-proxmox/pve/Root-Password.md | check on pve-srv-1/2/3; `chpasswd`-over-stdin proven with a test user (2026-10-25) |
| [`proxmox/snapshot-all-vms/main.yaml`](proxmox/snapshot-all-vms/main.yaml) | `proxmox` | DISRUPTIVE | Snapshot all running VMs across all Proxmox nodes. | syntax only |
| [`proxmox/snapshot-prune/main.yaml`](proxmox/snapshot-prune/main.yaml) | `proxmox` | DISRUPTIVE | Delete old pre-maintenance snapshots across all Proxmox nodes. | syntax only (crashed on every run until 2026-12-10) |
| [`proxmox/storage-report/main.yaml`](proxmox/storage-report/main.yaml) | `proxmox` | report | Proxmox storage pool usage report. | ✅ real |
| [`proxmox/vm-inventory/main.yaml`](proxmox/vm-inventory/main.yaml) | `proxmox` | report | Generate a full VM/CT inventory report across all Proxmox nodes. | ✅ real |
| [`proxmox/vm-startup-order/main.yaml`](proxmox/vm-startup-order/main.yaml) | `proxmox` | config | VM start/shutdown order and delays from `pve_vm_startup` in host_vars (checks each VM's name first; only changes what differs) | ✅ applied to pve-srv-1 (2026-10-25; dock-prod after its backup) |

## ubuntu

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`ubuntu/add-ssh-key.yaml`](ubuntu/add-ssh-key.yaml) | `my_hosts` (chosen per run) | config | Adds the running user's `~/.ssh/id_rsa.pub` to the hosts' authorized keys. New VMs get their keys from OpenTofu instead. | syntax only |
| [`ubuntu/backup-report/main.yaml`](ubuntu/backup-report/main.yaml) | `docker` | config | The `backup-report` helper every backup job calls: textfile metrics for the backup alerts + urgent ntfy to the app's topic on failure | ✅ applied to dock-prod, athena (2026-10-25) |
| [`ubuntu/audit-listening-ports/main.yaml`](ubuntu/audit-listening-ports/main.yaml) | `all` | report | Audit all TCP/UDP ports listening on non-loopback interfaces across all hosts. | ✅ check |
| [`ubuntu/audit-users/main.yaml`](ubuntu/audit-users/main.yaml) | `all` | report | User and privilege audit across all hosts. | ✅ real |
| [`ubuntu/check-ssh-config/main.yaml`](ubuntu/check-ssh-config/main.yaml) | `all` | report | SSH configuration audit across all hosts. | ✅ real (0 findings after ssh-baseline) |
| [`ubuntu/cluster-access/main.yaml`](ubuntu/cluster-access/main.yaml) | `athena` | config | Athena as the bastion for the Talos cluster: `talosctl`, `kubectl`, `ksops` and `kustomize` at the cluster's versions, `ssh dock-prod`, and the talosconfig and kubeconfig written by `talos/lab/scripts/credentials.sh` (when missing; `-e renew=true` for fresh ones) | new 2026-12-14, not run yet |
| [`ubuntu/drift-check/main.yaml`](ubuntu/drift-check/main.yaml) | the hosts of the playbooks it imports (not `dns_secondary`) | report (check mode) | The config playbooks that are safe in check mode (daemon-config, dns-client, vm-fwupd-off, synology-mount), run nightly with `--check --diff` by the template `ansible-drift` (`scripts/ansible-drift.sh`): a would-be change is drift (#481). Never applied | new 2026-12-18, not run yet |
| [`ubuntu/config-drift/main.yaml`](ubuntu/config-drift/main.yaml) | `athena`, `pve-srv-1`, `pve-srv-2`, `backup_servers` | config | Hourly timer on Athena: `scripts/config-drift.sh` compares the live UniFi, Tailscale and DNS configuration, the Proxmox backup jobs and the PBS jobs with git (read-only) and writes the result as Prometheus metrics; puts a read-only, Athena-only SSH key on pve-srv-1, pve-srv-2 and PBS for the job checks | not recorded here |
| [`ubuntu/core-install/install.yaml`](ubuntu/core-install/install.yaml) | `docker` | config |  | ✅ check |
| [`ubuntu/disk-health/main.yaml`](ubuntu/disk-health/main.yaml) | `all` | report | Disk health check using smartmontools. | ✅ check |
| [`ubuntu/disk-usage-report/main.yaml`](ubuntu/disk-usage-report/main.yaml) | `all` | report | Fleet disk-usage snapshot → one consolidated ntfy message. | ✅ real |
| [`ubuntu/dns-client/main.yaml`](ubuntu/dns-client/main.yaml) | `docker`, `runners`, `tofu_vms`, `pve`, `backup_servers` | config | Servers (Docker hosts, the runner VM, Proxmox hosts, PBS) resolve through BIND9 only (10.10.10.8); AdGuard is for the Home network | ✅ check (no changes) |
| [`ubuntu/drift-report/main.yaml`](ubuntu/drift-report/main.yaml) | `all` | report | Drift report: what on a host was configured outside the OS packages (cron, hand-made units, changed files in `/etc`, hand-installed software, containers not started from the repo). Saved to `/tmp/drift-report/<host>.txt` on the machine running Ansible. | not recorded here |
| [`ubuntu/host-inventory/main.yaml`](ubuntu/host-inventory/main.yaml) | `all` | report | Host inventory report — generates a markdown snapshot of every host: | ✅ real |
| [`ubuntu/journal-cleanup/main.yaml`](ubuntu/journal-cleanup/main.yaml) | `all` | config | Systemd journal cleanup. | ✅ check |
| [`ubuntu/log-shipper/main.yaml`](ubuntu/log-shipper/main.yaml) | `log_shipper` | config | Grafana Alloy as a native service on the VMs without an Alloy container (runner, unifi): the journal to Loki, Alloy's own metrics to Prometheus; then checks lines arrived and none were dropped | syntax only |
| [`ubuntu/lynis-scan/main.yaml`](ubuntu/lynis-scan/main.yaml) | `all` | report | Lynis security hardening audit. | ✅ check |
| [`ubuntu/merge-watch/main.yaml`](ubuntu/merge-watch/main.yaml) | `athena` | config | Timer on Athena, every minute: `scripts/merge-watch.sh` deploys and applies what was merged to main once CI passed (live since 2026-12-12; `-e merge_watch_live=false` for plan only), so CI holds no deploy token (Audit-2026-12 S-41) | ✅ plan mode 2026-12-08 to 12 |
| [`ubuntu/scheduled-jobs/main.yaml`](ubuntu/scheduled-jobs/main.yaml) | `athena` | config | Weekly, monthly and quarterly timers on Athena: `scripts/scheduled-jobs.sh` starts the templates in `ansible/semaphore/scheduled-jobs.tsv` with merge-watch's token from SOPS, so CI holds no Semaphore token (Audit-2026-12-09 S-49) | syntax only |
| [`ubuntu/nfs-health/main.yaml`](ubuntu/nfs-health/main.yaml) | `all` | report | NFS mount health check: a report by default, `-e remount=true` also re-mounts what failed. | ✅ real |
| [`ubuntu/reboot-machine-check.yaml`](ubuntu/reboot-machine-check.yaml) | `my_hosts` (chosen per run) | DISRUPTIVE | Reboots the hosts in `my_hosts` only when they need it (`/run/reboot-required` exists). | syntax only |
| [`ubuntu/reboot-machine.yaml`](ubuntu/reboot-machine.yaml) | `my_hosts` (chosen per run) | DISRUPTIVE | Reboot the hosts in `my_hosts`, one at a time. | syntax only |
| [`ubuntu/opentofu/main.yaml`](ubuntu/opentofu/main.yaml) | `athena` | config | OpenTofu and jq from OpenTofu's apt repository (Athena runs the applies of the `opentofu/` folders). Also run at the end of `setup-athena`. | new 2026-12-07 |
| [`ubuntu/opentofu-run/main.yaml`](ubuntu/opentofu-run/main.yaml) | `mgmt` (Athena) | config (apply) / report (plan) | `scripts/tofu.sh <folder> plan\|apply` on Athena from main, for the Semaphore templates `opentofu-plan` and `opentofu-apply`. apply refuses a plan that destroys or replaces anything unless `allow_destroy=true`; not for `bootstrap`. | new 2026-12-08 |
| [`ubuntu/setup-athena/main.yaml`](ubuntu/setup-athena/main.yaml) | `athena` | config | Bootstrap playbook for Athena (10.10.10.8) | ✅ check after path fix |
| [`ubuntu/setup-auth/main.yaml`](ubuntu/setup-auth/main.yaml) | `auth` (refuses to run without `-l auth`) | config | The auth VM before its stacks: `ubuntu/vm-base` (with its data disk), `docker/repo-checkout`, `docker/repo-sync`, `docker/published-ports-firewall`. From the Mac after `tofu apply`; also how the VM is rebuilt. | new 2026-12-15 |
| [`ubuntu/setup-potato-bind9/main.yaml`](ubuntu/setup-potato-bind9/main.yaml) | `ns2` (refuses to run without `-l ns2`) | config | The Le Potato before its BIND: `ubuntu/vm-base` on arm64. From the Mac after `bootstrap/le-potato/prepare-sd.sh`; also how it is rebuilt. | new 2026-12-17, syntax only |
| [`ubuntu/setup-edge/main.yaml`](ubuntu/setup-edge/main.yaml) | `edge` (refuses to run without `-l edge`) | config | The edge VM before Traefik: `ubuntu/vm-base`, `docker/repo-checkout`, `docker/repo-sync`, `docker/published-ports-firewall`. From the Mac after `tofu apply`; also how the VM is rebuilt. | new 2026-12-15 |
| [`ubuntu/setup-monitor/main.yaml`](ubuntu/setup-monitor/main.yaml) | `monitor` (refuses to run without `-l monitor`) | config | The monitoring VM before its services: `ubuntu/vm-base` (with its data disk at `/home/hughboi/data`), `docker/repo-checkout`, `docker/repo-sync`. From the Mac after `tofu apply`; also how the VM is rebuilt. | new 2026-12-04 |
| [`ubuntu/setup-runner/main.yaml`](ubuntu/setup-runner/main.yaml) | `runner` (refuses to run without `-l runner`) | config | The runner VM before its runner: `ubuntu/vm-base`, then `docker/ci-cleanup`. From the Mac after `tofu apply`; also how the VM is rebuilt. | ✅ real on runner (2026-12-03) |
| [`ubuntu/setup-torrent/main.yaml`](ubuntu/setup-torrent/main.yaml) | `torrent` (refuses to run without `-l torrent`) | config | The torrent VM: updates, guest agent, its TrueNAS share over the Storage card, and the download jobs it runs | syntax only |
| [`ubuntu/setup-nugs/main.yaml`](ubuntu/setup-nugs/main.yaml) | `torrent` (refuses to run without `-l torrent`) | config | The nugs archiver on the torrent VM: the Jellyfin share, the downloader built from its own code folder, its page and API; timers only with `-e nugs_live=true` | syntax only |
| [`ubuntu/nugs-state-copy/main.yaml`](ubuntu/nugs-state-copy/main.yaml) | `dock-prod,torrent` (refuses without that limit and `-e confirm=yes`) | config | Stops the nugs page and timers on dock-prod and copies its state to the torrent VM (the first half of the switch) | syntax only |
| [`ubuntu/setup-unifi/main.yaml`](ubuntu/setup-unifi/main.yaml) | `unifi` (refuses to run without `-l unifi`) | config | The UniFi controller VM: `ubuntu/vm-base` without Docker, Podman, swap, then Ubiquiti's UniFi OS Server installer, pinned and checksummed | syntax only |
| [`ubuntu/ssh-baseline/main.yaml`](ubuntu/ssh-baseline/main.yaml) | `docker:mgmt:proxmox:tailscale_gateway:backup_servers:runners:tofu_vms` | config | SSH baseline for every Linux host: keys only, no X11, 4 attempts (CIS value; 3 trips clients that offer severa | ✅ applied to dock-prod, athena, pve-srv-1 |
| [`ubuntu/tailscale-apply/main.yaml`](ubuntu/tailscale-apply/main.yaml) | `mgmt` | config | Applies the Tailscale policy or DNS file from main to the live tailnet; started by the pipeline after a merge. | first run 2026-11-29 (see the note in the playbook) |
| [`ubuntu/unifi-poller/main.yaml`](ubuntu/unifi-poller/main.yaml) | `unifi_os` | config | unpoller on the unifi VM: a pinned, checksummed binary, its own user and systemd unit, the view-only login from SOPS; then checks the metrics include the controller's numbers | syntax only |
| [`ubuntu/unifi-apply/main.yaml`](ubuntu/unifi-apply/main.yaml) | `mgmt` | config | Applies a UniFi file from main (networks, DHCP, Wi-Fi, firewall, clients) and checks the controller matches; started by the pipeline after a merge. | not run yet |
| [`ubuntu/tailscale-gateway/main.yaml`](ubuntu/tailscale-gateway/main.yaml) | `tailscale_gateway` | config | The Tailscale subnet router: Tailscale installed, packet forwarding on, the routes from `network/tailscale/devices.tsv` advertised. | written 2026-11-29, not run yet |
| [`ubuntu/ssl-cert-expiry/main.yaml`](ubuntu/ssl-cert-expiry/main.yaml) | `localhost` | report | TLS certificate expiry check. | ✅ check |
| [`ubuntu/time-sync-check/main.yaml`](ubuntu/time-sync-check/main.yaml) | `all` | report | NTP time synchronization check. | ✅ real |
| [`ubuntu/update/update.yaml`](ubuntu/update/update.yaml) | `all` | DISRUPTIVE | apt dist-upgrade on the Ubuntu VMs, one at a time, reboot when needed. Needs a limit; never Proxmox or PBS; Athena reboots only with `-e allow_athena_reboot=true`. | syntax only |
| [`ubuntu/vscode-server-cleanup/main.yaml`](ubuntu/vscode-server-cleanup/main.yaml) | Ubuntu hosts (`docker`, `mgmt`, `runners`, `tofu_vms`, `dns_secondary`, `tailscale_gateway`, `torrent`) | config | Keeps the two newest VS Code Remote servers in `~/.vscode-server` and removes the older ones (never one a running VS Code uses), plus its cached extension installers. Weekly from scheduled-jobs. | new 2026-12-17 |
| [`ubuntu/vm-base/main.yaml`](ubuntu/vm-base/main.yaml) | `tofu_vms` (one VM per run) | config | The base of every VM built by `opentofu/vms`: ssh-baseline, dns-client, one reboot of a VM that has never rebooted (its first boot leaves the network wait failed), vm-fwupd-off, Docker Engine (deb822 repo), node exporter (without the hardware collectors: no IPMI, SMART or NVMe on a VM), daemon-config, and the VM's data disk (formatted only if empty, mounted by label). Run through `setup-runner` / `setup-monitor`. | new 2026-12-04 |
| [`ubuntu/vm-fwupd-off/main.yaml`](ubuntu/vm-fwupd-off/main.yaml) | `docker`, `runners`, `tofu_vms` | config | Firmware updates (fwupd) off on the Ubuntu VMs. A VM has no firmware fwupd can update ("0 local | ✅ check (no changes) |
| [`ubuntu/lab-tls/main.yaml`](ubuntu/lab-tls/main.yaml) | `athena`, `dock-prod`, `monitor`, `log_shipper` | config | Lab CA certificates for mutual TLS: each host's own key (made on the host), certificates signed on the controller, renewed under 60 days, readers restarted. Monthly (scheduled-jobs). | new 2026-12-17 |

## vaultwarden

| Playbook | Hosts | Kind | What it does | Tested |
|---|---|---|---|---|
| [`vaultwarden/backup.yaml`](vaultwarden/backup.yaml) | `vaultwarden_host` | config | Installs the daily Vaultwarden backup timer on dock-prod (consistent copy, age-encrypted, test-restored every run, alerts via backup-report) and runs it once | ✅ applied to dock-prod (2026-10-25) |
| [`vaultwarden/db-vacuum.yaml`](vaultwarden/db-vacuum.yaml) | `vaultwarden_host` | DISRUPTIVE | Vaultwarden SQLite VACUUM: stops Vaultwarden, vacuums, starts it again. | syntax only |
