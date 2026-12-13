# Roadmap: a set-and-forget GitOps homelab

Written 2026-10-22 from a full review of what runs today. Goal (owner's words): *a super stable, fast,
reliable setup that can be relied upon for years — set it, forget it, and let automation handle
patching, updates and merges.* Docker ends up trimmed to its essentials; apps move to the mini PC
cluster (Talos, likely; k3s gets a comparison run).

Each item says **why**, **what** and its **state**. Items already tracked elsewhere link to their
issue instead of being repeated. Owner tasks are in #157.

## Where things stand (2026-10-22)

| Area | Today | Score |
|---|---|---|
| Source of truth | One repo, PRs only, CI on every PR, gitleaks, SOPS everywhere | ✅ |
| Deploys | Docker: deploy-on-merge via Semaphore. Talos: Argo CD (auto-sync). | ✅ |
| Updates (images/charts) | **Renovate** since 2026-10-22: weekly PRs, patch/digest auto-merge after green CI (`docs/Renovate.md`) | ✅ |
| OS patching | Docker VMs: Ubuntu unattended-upgrades (security only; dock-prod has 90 other updates pending). **Proxmox: none, 164 updates pending.** Talos/k8s: manual | ❌ |
| Backups | PBS: Docker hosts daily (since today), Talos weekly; restic on dock-prod → TrueNAS; Pocket ID every 15 min + daily test restore; Longhorn → TrueNAS | ⚠️ no off-site; restic unmonitored |
| Monitoring | **Two stacks** (Docker promgraftail + Talos kube-prometheus-stack), two Grafanas, two Lokis | ⚠️ duplicated |
| Alerting | One path since #158: ntfy + Discord + healthchecks.io dead man's switch | ✅ |
| Scheduled maintenance | Semaphore has **no schedules**; maintenance playbooks exist but only run by hand | ❌ |
| Ansible | ~90 playbooks, **8 inventories**, dead platforms (RKE2, Swarm, netboot, UniFi) mixed in | ⚠️ |
| DNS | BIND (servers) + AdGuard (Wi-Fi/IoT), DoT to Quad9; one BIND, no secondary | ⚠️ #6 |
| Network | Fast and clean inside pve-srv-1; one 1 Gb/s uplink | ⚠️ #157 |

## Phase 1: make it run itself (now, on the current lab)

1. **Renovate** (images, Helm charts, Talos/k8s versions, OpenTofu providers, Actions).
   - *Why:* every version is pinned (good), so nothing updates unless someone bumps it.
   - *What:* a scheduled Gitea Actions workflow runs Renovate against this repo. Policy: patch and
     digest updates **auto-merge** once CI is green (Gitea "merge when checks succeed"); minor
     updates auto-merge for low-risk apps, PR for the rest; **major updates always wait for you**.
     Grouped (one PR per stack, e.g. "monitoring"), weekend schedule, dependency dashboard issue.
     Merges then deploy by themselves (deploy-on-merge / Argo CD).
   - *Needs you:* a Gitea bot user + token stored as an Actions secret.
   - *State (2026-11-30):* **done.** `.gitea/workflows/renovate.yaml` runs it twice a day as `renovate-bot`, config in `renovate.json`. As built: new PRs on Monday 1-6 am (not the weekend), Renovate merges patch and digest updates itself after green CI (Gitea's "merge when checks succeed" is not used), and minor updates wait for a person except for CI actions ([Renovate.md](Renovate.md)).
2. **Scheduled maintenance in Semaphore** (in git, not clicked together).
   - *Why:* the playbooks exist, but nothing runs them.
   - *What:* Semaphore templates + schedules created from a file in the repo (Semaphore API), e.g.
     weekly: image prune, disk/SMART report, cert expiry; monthly: OS patching (below), Lynis scan,
     restore drill; daily: backup verification. Results to ntfy `/homelab`.
   - *State (2026-11-30):* **done, built differently.** The templates are a file in git (`ansible/semaphore/templates.json`, applied with `scripts/semaphore-templates.sh`). Semaphore itself still has no schedules: `ansible/semaphore/scheduled-jobs.tsv` (timers on Athena since 2026-12-12) decides when and starts the templates (weekly: image prune, disk health, SSH baseline, snapshot prune; monthly: SSH, user and port audits, host and VM inventory, Lynis, Postgres maintenance), and a failed job pings ntfy `/ci`. Certificate expiry is watched by Prometheus instead, and PBS verifies backups daily by itself. Not scheduled yet: OS updates (item 3), the Vaultwarden database vacuum and a restore drill. Everything on a timer: [Schedules.md](Schedules.md).
3. **OS patching that doesn't need you.**
   - Docker VMs: unattended-upgrades for **all** updates (not only security), automatic reboot in a
     window when required, ntfy on reboot. Ansible-managed.
   - Proxmox: monthly `cluster-update` playbook (exists) from Semaphore: apt dist-upgrade, reboot
     only if the kernel changed, with all VMs shut down/started cleanly (guest agents). Today it's
     one host, so that's a short outage per month; with the cluster it becomes a rolling update.
   - *State (2026-11-30):* open. The playbooks exist (`ansible/playbooks/ubuntu/update`, `ansible/playbooks/proxmox/cluster-update`) but neither is a Semaphore template or in `ansible/semaphore/scheduled-jobs.tsv`.
4. **Ansible overhaul** (requested): one inventory, shared variables (ntfy URL, hosts) in
   `group_vars`, dead playbooks to `_sunset/`, every playbook syntax-checked in CI and dry-run
   (`--check`) where safe, new maintenance playbooks. A tidy `ansible/` you can learn in one look.
   - *State (2026-11-30):* **done** except the dry runs: one inventory (`ansible/inventories/hosts.ini`), shared variables in `ansible/inventories/group_vars/`, retired playbooks in `ansible/playbooks/_sunset/`, and CI syntax-checks and lints every changed playbook (all of them every Sunday). CI does not run `--check` against hosts.
5. **Backups you can trust without looking:**
   - restic (dock-prod → TrueNAS): alert when it hasn't succeeded in 26 h (healthchecks.io ping
     from the restic container, or a Prometheus exporter).
   - PBS: verify jobs + prune/GC schedules on the datastore, and alert on failed tasks (exporter
     already deployed; blocked only by the unmounted Synology datastore).
   - Off-site: when the extra storage arrives (#6).
   - *State (2026-11-30):* restic and PBS **done**, off-site open. restic and every other backup job report through `backup-report`, and Prometheus alerts when one fails, goes stale or stops reporting (`apps/docker/monitoring/prometheus/rules/backups.yaml`). PBS's verify, prune and garbage-collection jobs are in git (`proxmox/pbs-jobs.json`), `pbs-freshness` alerts when a VM's newest backup is too old, and PBS sends its own task results to ntfy `/pbs`. The Synology datastore is still untouched and there is no second copy ([Backup-Recovery.md](Backup-Recovery.md)).
6. **Trim the Docker monitoring stack.** Keep exporters on the Docker hosts; one Grafana / Loki /
   Prometheus (the cluster's) for everything. Retire InfluxDB + Telegraf (container metrics via
   cAdvisor or Alloy instead). The Docker Alertmanager is already gone (#158).
   - *State (2026-11-30):* **decided the other way.** The one central stack is the Docker one (`apps/docker/monitoring`: Prometheus, Alertmanager, Grafana, Loki; on dock-prod until 2026-12-07, now on its own VM, `monitor`), because alerting must not depend on the cluster it watches; the cluster's Prometheus sends its metrics and alerts there and runs a second Alertmanager as an HA pair ([Notifications.md](Notifications.md)). cAdvisor and Alloy are in. *2026-12-07:* InfluxDB and Telegraf **retired** (`apps/docker/_sunset/telegraf-influxdb`), and the stack moved to the monitor VM; dock-prod only runs the agents (`apps/docker/alloy-dock-prod`), which push.
7. **Retire tools GitOps made redundant:** Portainer (manual changes = drift), Glances (Grafana's
   node dashboards cover it). Prune the 121 images on dock-prod (64 containers).
   - *State (2026-11-30):* image pruning **done** (weekly `docker-image-prune`). Portainer and Glances are still deployed (`apps/docker/portainer`, `apps/docker/glances`).

## Phase 2: the mini PC cluster (pve-srv-2/3/4)

Decisions so far: next-build notes (Longhorn on the 500 GB SATA disks, AMD iGPU, Pocket ID OIDC on
the API server, Arc A380 out of dock-prod).

- **Everything from git, including the cluster itself:** Proxmox VMs by OpenTofu (+ cloud-init),
  Talos machine configs from the repo (talhelper or plain patches), then Argo CD takes over. A
  rebuild is `tofu apply` + `bootstrap.sh` + wait.
  - *State (2026-11-30):* **done** with OpenTofu in `opentofu/talos` (six VMs, one control plane and one worker per mini PC, machine configs from `talos/lab/` as plain patches, no talhelper), then `talos/lab/scripts/bootstrap.sh` and `apps/kubernetes/talos/deploy.sh`. A rebuild with new VM IDs (351-353, 361-363) is planned for December 2026.
- **Talos and Kubernetes upgrades on autopilot:** an upgrade controller (e.g. *tuppr* or
  system-upgrade-controller with `talosctl`), driven by version bumps that Renovate opens.
  - *State (2026-11-30):* half done. Renovate opens the Talos and Cilium PRs, but there is no upgrade controller in the cluster: the upgrade itself is still run by hand (`talos/lab/scripts/upgrade.sh`, [9-talos 12.4](9-talos/12-Operations.md#124-upgrade-talos)).
- **Network:** storage VLAN 40 (MTU 9000) on the second NIC of each mini PC, 2.5 GbE switch ports,
  Corosync on its own VLAN (Performance-Baseline.md has the reasoning).
- **Platform completeness:** egress NetworkPolicies, securityContext everywhere, Trivy Operator,
  Kyverno (or Pod Security admission) policies, Velero or Longhorn backups to TrueNAS + off-site,
  Reloader (pods restart when their secret changes), descheduler.
  - *State (2026-11-30):* descheduler is deployed. Trivy Operator, Kyverno, Velero and Reloader are not in `apps/kubernetes/talos/`. Longhorn and etcd backups to TrueNAS run nightly again since 2026-12-08 (over a VLAN 40 card); the daily PBS backup of the Talos VMs is a second copy.
- **One monitoring stack** on the cluster, scraping the Docker hosts, Proxmox, PBS, the NAS units
  and UniFi.
  - *State (2026-11-30):* decided the other way, see Phase 1 item 6: the central stack is on dock-prod and the cluster sends to it.
- **App moves:** work through every Docker app on the cluster first (Talos), then pick
  Talos vs k3s. Immich/Jellyfin without the Arc (CPU ML, VAAPI on the iGPU if needed).
  - *State (2026-11-30):* Talos it is; k3s was never built and is retired ([_sunset/7-k3s](_sunset/7-k3s/index.md)). 15 apps run on the cluster as fresh instances (`apps/kubernetes/talos/apps/`); production data is still on Docker. Immich and Jellyfin stay on Docker with the Arc GPU (their Talos copies are in `apps/kubernetes/talos/_sunset/`).

## Phase 3: Docker down to its essentials

What should stay on Docker even with a cluster (it must work when the cluster doesn't):
**Traefik for the Docker side, BIND (Athena), Gitea + Semaphore (Athena), the CI runner (its own VM), Pocket ID,
Vaultwarden, ntfy, AdGuard**, and anything needing the Arc GPU until it's gone. Everything else
moves. Then:

- **dock-prod as cattle:** rebuild it from the cloud-init VM template with OpenTofu + an Ansible
  bootstrap instead of converting the hand-installed VM in place. With `ssh_deletekeys: false` and a
  fixed instance-id, cloud-init stops being a surprise (the Athena host-key change on 2026-10-22).
  Data comes back from restic/PBS; compose comes from git.
- **A second BIND outside Proxmox** (Le Potato) with a keepalived VIP (#6).

## Smaller polish (any time)

- dock-prod's hostname is still `ubnt-prod`.
- NFS: one version (4.2) for all mounts; mounts to VLAN 40 (#5).
- ntfy reachable off-network for full message text (`docs/Notifications.md`, *Why some
  notifications arrive empty*): your decision.
- Containers on dock-prod resolve short names through the `hughboi.cc` search domain and BIND's
  wildcard (`nslookup traefik` → 10.10.10.10). Normal apps are fine; drop the search domain from
  dock-prod's netplan when it's rebuilt.
- Tailscale gateway VM: `rtl8139` NIC → virtio. **Done 2026-11-29** ([BUILD.md, Phase 8](BUILD.md#phase-8--remote-access-the-tailscale-gateway)).

## Changelog of this plan

| Date | Change |
|---|---|
| 2026-10-22 | Written. Done the same day: notifications (#158), daily Docker-host backups, Athena guest agent, Proxmox notifications fixed live, Mailrise + Docker Alertmanager retired (#158), CI runner repo-scoped, Bento homepage (#156) |
| 2026-11-30 | Documentation check against the repo: a *State (2026-11-30)* line added under each item that is done, half done or decided differently. The table "Where things stand (2026-10-22)" is left as the record of that day |
