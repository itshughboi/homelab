---
tags: [area/planning, type/reference]
reviewed: 2026-12-18
---

# Roadmap: a set-and-forget GitOps homelab

Written 2026-10-22 from a full review of what runs today. Goal (owner's words): *a super stable, fast, reliable setup that can be relied upon for years — set it, forget it, and let automation handle patching, updates and merges.* Docker ends up trimmed to its essentials; apps move to the mini PC cluster (Talos, likely; k3s gets a comparison run).

Each item says **why**, **what** and its **state**. Items already tracked elsewhere link to their issue instead of being repeated. Owner tasks are in #157.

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
| DNS | BIND (servers), Quad9 for every other network (Home moves to the Talos AdGuard at step 5d), DoT to Quad9; one BIND, no secondary | ⚠️ #6 |
| Network | Fast and clean inside pve-srv-1; one 1 Gb/s uplink | ⚠️ #157 |

## Phase 1: make it run itself (now, on the current lab)

1. **Renovate** (images, Helm charts, Talos/k8s versions, OpenTofu providers, Actions).
   - *Why:* every version is pinned (good), so nothing updates unless someone bumps it.
   - *What:* a scheduled Gitea Actions workflow runs Renovate against this repo. Policy: patch and digest updates **auto-merge** once CI is green (Gitea "merge when checks succeed"); minor updates auto-merge for low-risk apps, PR for the rest; **major updates always wait for you**. Grouped (one PR per stack, e.g. "monitoring"), weekend schedule, dependency dashboard issue. Merges then deploy by themselves (deploy-on-merge / Argo CD).
   - *Needs you:* a Gitea bot user + token stored as an Actions secret.
   - *State (2026-11-30):* **done.** `.gitea/workflows/renovate.yaml` runs it twice a day as `renovate-bot`, config in `renovate.json`. As built: new PRs on Monday 1-6 am (not the weekend), Renovate merges patch and digest updates itself after green CI (Gitea's "merge when checks succeed" is not used), and minor updates wait for a person except for CI actions ([Renovate.md](Renovate.md)).
2. **Scheduled maintenance in Semaphore** (in git, not clicked together).
   - *Why:* the playbooks exist, but nothing runs them.
   - *What:* Semaphore templates + schedules created from a file in the repo (Semaphore API), e.g. weekly: image prune, disk/SMART report, cert expiry; monthly: OS patching (below), Lynis scan, restore drill; daily: backup verification. Results to ntfy `/homelab`.
   - *State (2026-11-30):* **done, built differently.** The templates are a file in git (`ansible/semaphore/templates.json`, applied with `scripts/semaphore-templates.sh`). Semaphore itself still has no schedules: `ansible/semaphore/scheduled-jobs.tsv` (timers on Athena since 2026-12-12) decides when and starts the templates (weekly: image prune, disk health, SSH baseline, snapshot prune; monthly: SSH, user and port audits, host and VM inventory, Lynis, Postgres maintenance), and a failed job pings ntfy `/ci`. Certificate expiry is watched by Prometheus instead, and PBS verifies backups daily by itself. Not scheduled yet: OS updates (item 3), the Vaultwarden database vacuum and a restore drill. Everything on a timer: [Schedules.md](Schedules.md).
3. **OS patching that doesn't need you.**
   - Docker VMs: unattended-upgrades for **all** updates (not only security), automatic reboot in a window when required, ntfy on reboot. Ansible-managed.
   - Proxmox: monthly host updates: apt dist-upgrade, reboot only if the kernel changed, with the VMs shut down and started cleanly.
   - *State (2026-12-12):* the mini PCs: `talos/lab/scripts/host-update.sh` (from the Mac: it needs the cluster admin config), one host at a time with the cluster and Longhorn healthy between hosts; `cluster-update` retired. Docker VMs: `ansible/playbooks/ubuntu/update`, monthly on a timer since 2026-12-18 (Phase 5a). The mini PCs are still started by hand.
4. **Ansible overhaul** (requested): one inventory, shared variables (ntfy URL, hosts) in `group_vars`, dead playbooks to `_sunset/`, every playbook syntax-checked in CI and dry-run (`--check`) where safe, new maintenance playbooks. A tidy `ansible/` you can learn in one look.
   - *State (2026-11-30):* **done** except the dry runs: one inventory (`ansible/inventories/hosts.ini`), shared variables in `ansible/inventories/group_vars/`, retired playbooks in `ansible/playbooks/_sunset/`, and CI syntax-checks and lints every changed playbook (all of them every Sunday). CI does not run `--check` against hosts.
5. **Backups you can trust without looking:**
   - restic (dock-prod → TrueNAS): alert when it hasn't succeeded in 26 h (healthchecks.io ping from the restic container, or a Prometheus exporter).
   - PBS: verify jobs + prune/GC schedules on the datastore, and alert on failed tasks (exporter already deployed; blocked only by the unmounted Synology datastore).
   - Off-site: when the extra storage arrives (#6).
   - *State (2026-11-30):* restic and PBS **done**, off-site open. restic and every other backup job report through `backup-report`, and Prometheus alerts when one fails, goes stale or stops reporting (`apps/docker/monitoring/prometheus/rules/backups.yaml`). PBS's verify, prune and garbage-collection jobs are in git (`proxmox/pbs-jobs.json`), `pbs-freshness` alerts when a VM's newest backup is too old, and PBS sends its own task results to ntfy `/pbs`. The Synology datastore is still untouched and there is no second copy ([Backup-Recovery.md](Backup-Recovery.md)).
6. **Trim the Docker monitoring stack.** Keep exporters on the Docker hosts; one Grafana / Loki / Prometheus (the cluster's) for everything. Retire InfluxDB + Telegraf (container metrics via cAdvisor or Alloy instead). The Docker Alertmanager is already gone (#158).
   - *State (2026-11-30):* **decided the other way.** The one central stack is the Docker one (`apps/docker/monitoring`: Prometheus, Alertmanager, Grafana, Loki; on dock-prod until 2026-12-07, now on its own VM, `monitor`), because alerting must not depend on the cluster it watches; the cluster's Prometheus sends its metrics and alerts there and runs a second Alertmanager as an HA pair ([Notifications.md](Notifications.md)). cAdvisor and Alloy are in. *2026-12-07:* InfluxDB and Telegraf **retired** (`apps/docker/_sunset/telegraf-influxdb`), and the stack moved to the monitor VM; dock-prod only runs the agents (`apps/docker/alloy-dock-prod`), which push.
7. **Retire tools GitOps made redundant:** Portainer (manual changes = drift), Glances (Grafana's node dashboards cover it). Prune the 121 images on dock-prod (64 containers).
   - *State (2026-11-30):* image pruning **done** (weekly `docker-image-prune`). Portainer and Glances were still deployed then; both retired on 2026-12-03 (`apps/docker/_sunset/portainer`, `apps/docker/_sunset/glances`).

## Phase 2: the mini PC cluster (pve-srv-2/3/4)

Decisions so far: next-build notes (Longhorn on the 500 GB SATA disks, AMD iGPU, Pocket ID OIDC on the API server, Arc A380 out of dock-prod).

- **Everything from git, including the cluster itself:** Proxmox VMs by OpenTofu (+ cloud-init), Talos machine configs from the repo (talhelper or plain patches), then Argo CD takes over. A rebuild is `tofu apply` + `bootstrap.sh` + wait.
  - *State (2026-11-30):* **done** with OpenTofu in `opentofu/talos` (six VMs, one control plane and one worker per mini PC, machine configs from `talos/lab/` as plain patches, no talhelper), then `talos/lab/scripts/bootstrap.sh` and `apps/kubernetes/talos/deploy.sh`. A rebuild with new VM IDs (351-353, 361-363) is planned for December 2026.
- **Talos and Kubernetes upgrades on autopilot:** an upgrade controller (e.g. *tuppr* or system-upgrade-controller with `talosctl`), driven by version bumps that Renovate opens.
  - *State (2026-11-30):* half done. Renovate opens the Talos and Cilium PRs, but there is no upgrade controller in the cluster: the upgrade itself is still run by hand (`talos/lab/scripts/upgrade.sh`, [9-talos 12.4](9-talos/12-Operations.md#124-upgrade-talos)).
- **Network:** storage VLAN 40 (MTU 9000) on the second NIC of each mini PC, 2.5 GbE switch ports, Corosync on its own VLAN (Performance-Baseline.md has the reasoning).
- **Platform completeness:** egress NetworkPolicies, securityContext everywhere, Trivy Operator, Kyverno (or Pod Security admission) policies, Velero or Longhorn backups to TrueNAS + off-site, Reloader (pods restart when their secret changes), descheduler.
  - *State (2026-11-30):* descheduler is deployed. Trivy Operator, Kyverno, Velero and Reloader are not in `apps/kubernetes/talos/`. Longhorn and etcd backups to TrueNAS run nightly again since 2026-12-08 (over a VLAN 40 card); the daily PBS backup of the Talos VMs is a second copy.
- **One monitoring stack** on the cluster, scraping the Docker hosts, Proxmox, PBS, the NAS units and UniFi.
  - *State (2026-11-30):* decided the other way, see Phase 1 item 6: the central stack is on dock-prod and the cluster sends to it.
- **App moves:** work through every Docker app on the cluster first (Talos), then pick Talos vs k3s. Immich/Jellyfin without the Arc (CPU ML, VAAPI on the iGPU if needed).
  - *State (2026-11-30):* Talos it is; k3s was never built and is retired ([_sunset/7-k3s](_sunset/7-k3s/index.md)). 15 apps run on the cluster as fresh instances (`apps/kubernetes/talos/apps/`); production data is still on Docker. Immich and Jellyfin stay on Docker with the Arc GPU (their Talos copies are in `apps/kubernetes/talos/_sunset/`).

## Phase 3: Docker down to its essentials

What should stay on Docker even with a cluster (it must work when the cluster doesn't): **Traefik for the Docker side, BIND (Athena), Gitea + Semaphore (Athena), the CI runner (its own VM), Pocket ID, Vaultwarden, ntfy**, and anything needing the Arc GPU until it's gone. Everything else moves. Then:

- **dock-prod as cattle:** rebuild it from the cloud-init VM template with OpenTofu + an Ansible bootstrap instead of converting the hand-installed VM in place. With `ssh_deletekeys: false` and a fixed instance-id, cloud-init stops being a surprise (the Athena host-key change on 2026-10-22). Data comes back from restic/PBS; compose comes from git.
- **A second BIND outside Proxmox** (Le Potato) with a keepalived VIP (#6).

*State (2026-12-15):* decided differently. dock-prod is not rebuilt as cattle: it is emptied and retired, and what "must work when the cluster doesn't" gets its own small VMs. Phase 4 is the plan.

## Phase 4: dock-prod dissolves into single-purpose VMs (decided 2026-12-15)

**Why.** dock-prod is the one machine built by hand, the one changed and restarted most, and everything depends on it: the proxy for every `hughboi.cc` name, sign-in, the password vault, notifications. Splitting it turns the last pet into machines made by OpenTofu and a playbook, keeps the proxy, the identity provider and the bastion apart (one flaw does not hand over everything), and lets pve-srv-1 shrink to a small box.

**The line.** Apps run on Talos. What is needed to fix or rebuild Talos stays outside it, as VMs: the bastion (Athena), the front door, sign-in and the vault, monitoring, git. No LXC containers: VMs only, patched and kept in shape by the Ansible playbooks like the others.

**Where each thing on dock-prod goes**

| On dock-prod today | Goes to |
|---|---|
| Traefik | `edge`, a VM that runs only Traefik (10.10.10.14): every route declared in a file in git, no Docker socket; app ports elsewhere accept connections from it alone |
| Pocket ID, oauth2-proxy, Vaultwarden | `auth`, the identity and secrets VM (10.10.10.16): separate containers and data folders, no shared Docker network, each with its own backup job |
| ntfy | the monitor VM, so Alertmanager hands alerts over locally; `edge` routes its name |
| Jellyfin, both Immich instances | a media VM on pve-nas, next to their libraries on TrueNAS. Built without a GPU first (passing the host's graphics to a VM takes the host's own video output away, and with it the KVM) |
| the docs site | Athena |
| nugs-ui | the torrent VM |
| AdGuard, Unbound | retired: no network's DHCP hands them out, and BIND has its own Unbound beside it on Athena |
| restic, Alloy, cAdvisor, the exporters | nothing: they exist to back up and watch dock-prod itself |

**Order.** One migration in flight at a time, each finished and its old copy moved to `_sunset` before the next starts.

1. `edge`: takes the routes to everything that is not on dock-prod and passes every other name through to dock-prod's Traefik; then the wildcard DNS record points at it.
2. `auth` with Pocket ID, oauth2-proxy and Vaultwarden. Before the old copies are retired, the VM is restored once from its backup as a test.
3. ntfy to the monitor VM.
4. The Talos rebuild, as its own event: not in the same week as the `edge` cutover.
5. pve-nas: TrueNAS and PBS move there, then the media VM.
6. dock-prod's last routes move to `edge`; dock-prod is retired.
7. The remaining VMs on pve-srv-1 are sized from their measured peaks (the 30 days to 2026-12-15: Athena 2.6 GiB, monitor 2.2, runner 1.7, unifi 2.1), with 4 GiB kept for the host: about 26 to 28 GiB in all. Then the two 32 GiB modules move to pve-nas and pve-srv-1 runs on 32 GiB.

*State (2026-12-18):* steps 1 to 3 are done. `edge` serves `*.hughboi.cc` since 2026-12-15 and passes the names still on dock-prod through to its Traefik; Pocket ID, oauth2-proxy and Vaultwarden run on `auth`; ntfy is on the monitor VM; the docs site is on Athena; AdGuard and Unbound on dock-prod are retired. Left on dock-prod: Jellyfin, both Immich instances, restic and the Traefik behind the edge (steps 5 and 6). nugs-ui, planned for the torrent VM, has never had a folder in this repo, so its state is not known from git. The Talos rebuild (step 4) is being prepared (#363, #397). The decision itself: [ADR 4](adr/0004-single-purpose-vms-instead-of-dock-prod.md).

**Later.** A second `edge` on pve-nas (other hardware) sharing one floating address with the first through keepalived, each with its own certificate: the same idea as the second BIND. Pocket ID and Vaultwarden get separate VMs only if one of them is exposed to the internet, other people get accounts, or Vaultwarden starts signing in through Pocket ID.

**Not solved by this.** `edge`, `auth`, Athena and the monitor VM still share one physical host. Until there is other hardware, the protection against losing it is PBS and a restore that has been tried.

## Phase 5: the gaps between this and a lab that runs itself (reviewed 2026-12-17)

**Why.** Phases 1 to 4 made the lab reproducible and watched. What is left falls into four kinds: things still started by a person (upgrades, patching), things that are checked but never enforced (policies, configuration of the hosts), traffic and data that are not yet protected the way the security standard says (`CLAUDE.md`, "Security"), and blind spots (what a container does at run time, request paths across services). Each item below says what closes it and what it waits on. Ordered by how much it buys per hour of work.

**Done in this review:** Trivy Operator scans every running image daily for vulnerabilities that have a fix, secrets baked in, misconfigured workloads and roles, and alerts when a fixable critical is still running after a week (#742, runbook chapter 20 in that PR). Reloader restarts an app when a secret it uses changes, so a rotated secret reaches the pods by itself (#743, [runbook 8.4](9-talos/08-Secrets-SOPS.md#84-edit-rotate-revoke)).

### 5a. Nothing waits for a person to start it

| Gap | Today | Closes it | Waits on |
|---|---|---|---|
| **Talos and Kubernetes upgrades** | Renovate opens the PR, then `talos/lab/scripts/upgrade.sh` by hand (#491 is one waiting now) | *tuppr* in the cluster: a `TalosUpgrade` / `KubernetesUpgrade` object in git that Renovate bumps; it upgrades one node at a time and waits for Longhorn and the nodes to be healthy between them | A machine-config patch on every node, `features.kubernetesTalosAPIAccess` with role `os:admin` for the namespace `system-upgrade` only, applied with talosctl. `os:admin` from inside the cluster is a big grant: only tuppr's namespace gets it, and the egress baseline (5b) should come first. Fits into the Talos rebuild (#363, branch `talos-rebuild-prep`) |
| **OS updates on the VMs** | Done 2026-12-18 (run by hand that day on every VM but Athena and the Tailscale gateway): `ubuntu-update` monthly, the 1st at 05:00 Denver, one line per VM in `ansible/semaphore/scheduled-jobs.tsv` with monitor last; reboot only when `/var/run/reboot-required` exists | Athena and the Tailscale gateway stay by hand: Semaphore runs on Athena, and the gateway is the way in from outside | A second gateway (or Athena's Tailscale as a fallback) before the gateway goes on the timer |
| **Proxmox host updates** | `ansible/playbooks/proxmox/repos` by hand; the mini PCs by `talos/lab/scripts/host-update.sh` from the Mac | The same monthly job for pve-srv-1 (VMs shut down in the start order) once Phase 4 has emptied dock-prod; the mini PCs from Athena (`ubuntu/cluster-access` gives it the kubeconfig) | Phase 4 step 6 for pve-srv-1; `cluster-access` run once for the mini PCs |
| **Image releases of our own apps** | `setbook` and the CI image are built on Athena and run as `:latest`, released with a manual `rollout restart` (against the pinned-image rule) | Build in Gitea Actions on merge, push `:<git sha>`, Renovate (or an image-updater) bumps the tag in git, Argo CD rolls it out | Nothing; one workflow per image. Best done with 5c's signing |

### 5b. Checked, then enforced

| Gap | Today | Closes it | Waits on |
|---|---|---|---|
| **Host configuration drift** (#481) | Done 2026-12-17/18: `ansible-drift.timer` on Athena runs the Semaphore template `ansible-drift` nightly (`ansible/playbooks/ubuntu/drift-check`: daemon-config, dns-client, vm-fwupd-off, synology-mount with `--check --diff`), and `scripts/ansible-drift.sh` turns each host's PLAY RECAP into `homelab_config_drift{check="ansible-<host>"}` for the ConfigDrift alert. First run by hand 2026-12-18: all 12 hosts in sync | More config playbooks in `drift-check`, each after a clean check run of its own | Nothing |
| **Kyverno blocks instead of reporting** | Four policies, all audit (`docs/9-talos/18-Policy.md`) | One policy at a time to `Deny` once the dashboard shows none failing; then `forceFailurePolicyIgnore` off and CI's Kyverno job made blocking | Your look at the dashboard; pinned tags and the default namespace are likely clean already |
| **Egress from pods** (S-04 in #216) | Apps deny ingress by default; outbound, any pod reaches the management network (Proxmox, Semaphore, Gitea). Being measured since branch `hubble-egress-metrics`: Hubble counts every connection from a pod to a private address outside the cluster (`hubble_flows_to_world_total`, [9-talos 5.5](9-talos/05-Networking-Cilium.md#55-hubble-see-the-traffic)) | A `CiliumClusterwideNetworkPolicy` baseline (DNS, in-cluster, internet minus RFC 1918), then per-app allows written from that metric; `hubble_drop_total` shows what the baseline still blocks. No audit mode: Cilium's is for the whole agent and would switch off the ingress policies too | A manual sync of `cilium` and the Talos rule `hubble-metrics`, then a week of the metric |
| **The cluster's own upgrades rehearsed** | The failover drill in #215 has never run | A monthly drill in Semaphore: cordon and drain one worker, wait for every app's probe and Longhorn to be healthy, uncordon; the time recorded as a metric so a slower failover alerts | Athena's `cluster-access` (kubeconfig) |

### 5c. Protected the way the standard says

| Gap | Today | Closes it | Waits on |
|---|---|---|---|
| **Pod traffic between nodes is plain** | Cilium has no encryption: app to database, Prometheus scrapes, Trivy jobs to their server cross the wire unencrypted when the pods are on different workers | Cilium transparent encryption, WireGuard (`encryption.enabled: true`, `type: wireguard`, node-to-node too) in `talos/lab/cilium/values.yaml` | Cilium is a manual-sync app: a planned restart of every Cilium agent. Best done in the Talos rebuild (#363) |
| **Argo CD reads git over plain HTTP** | Every Application points at `http://10.10.10.8:3000` (S-09's last part) | `https://gitea.hughboi.cc` with the lab CA trusted by the repo-server, or SSH with a pinned host key; one find-and-replace once the repo credential is moved | Deciding whether the cluster may depend on `edge` for git (HTTPS through the proxy) or gets a direct TLS port on Athena |
| **Off-site backups** (#496, #342) | Everything is in one house: PBS, TrueNAS, the Synology | restic copy to the Synology at the parents' house; PBS encryption with the key outside the lab | The Synology being set up there |
| **Signed images and verified deploys** | Images are pinned by tag; nothing proves where our own images came from | cosign signatures and an SBOM from the build workflow (5a), and a Kyverno `ImageValidatingPolicy` that admits only signed images from `gitea.hughboi.cc` | 5a's build workflow |

### 5d. Blind spots

| Gap | Today | Closes it | Waits on |
|---|---|---|---|
| **What a container does at run time** | Done 2026-12-18, watching only: Tetragon reports shells and network tools started in app containers (runbook 21, `ShellInAppContainer`) | Next: tracing policies (writes to `/etc`, connections to the management network), then enforcement for what must never happen | A few weeks of its events, to know the normal |
| **What the logs say** | Done 2026-12-18: Loki's ruler evaluates `apps/docker/monitoring/loki/rules/` (anonymous ntfy publishes, plain monitoring ports, SSH failures, OOM kills) | More rules as needs show up: BIND errors, Argo CD sync errors from the logs, the Proxmox hosts once their logs are shipped | Proxmox and PBS logs in Loki for the login rules |
| **Request paths across services** | Metrics and logs, no traces: a slow Paperless page can't be followed into Postgres or Tika | Tempo on the monitor VM, Alloy receiving OpenTelemetry, apps that speak it (Traefik first: one setting gives a span per request through the proxy) | Disk on the monitor VM (traces are kept 7 days) |
| **Power and heat as data** | Temperatures yes, power no; no UPS | NUT on a UPS (#215) with its exporter, so a power cut shuts the hosts down in order and shows in Grafana | Buying a UPS |
| **Help reading an alert** | Alerts link to a runbook; the reading is yours | An assistant that gets the alert, runs read-only queries (Prometheus, Loki, `kubectl get`) and posts a first diagnosis next to the alert in ntfy. Read-only by design: it never changes anything | Your choice of model and where it runs; the read-only access is mostly there (oauth2-proxy, Headlamp's account) |

### Order

1. Tetragon and the egress audit (5d, 5b): both only observe at first, nothing can break. Tetragon is in (2026-12-18); the egress metric is collected since 2026-12-18 (23:05 Denver), so the allows can be read from a full week on 2026-12-26.
2. OS updates on a timer (5a): done 2026-12-18.
3. With the Talos rebuild (#363): tuppr's machine-config patch and Cilium WireGuard, so the cluster restarts once for all three.
4. Host drift check (5b): done 2026-12-18; more playbooks join it one at a time.
5. Our own images built, signed and verified (5a, 5c).
6. Kyverno to `Deny`, one policy at a time.

## Smaller polish (any time)

- dock-prod's hostname is still `ubnt-prod`.
- NFS: one version (4.2) for all mounts; mounts to VLAN 40 (#5).
- ntfy reachable off-network for full message text (`docs/Notifications.md`, *Why some notifications arrive empty*): your decision.
- Containers on dock-prod resolve short names through the `hughboi.cc` search domain and BIND's wildcard (`nslookup traefik` → 10.10.10.10). Normal apps are fine; drop the search domain from dock-prod's netplan when it's rebuilt.
- Tailscale gateway VM: `rtl8139` NIC → virtio. **Done 2026-11-29** ([BUILD.md, Phase 8](BUILD.md#phase-8--remote-access-the-tailscale-gateway)).

## Changelog of this plan

| Date | Change |
|---|---|
| 2026-10-22 | Written. Done the same day: notifications (#158), daily Docker-host backups, Athena guest agent, Proxmox notifications fixed live, Mailrise + Docker Alertmanager retired (#158), CI runner repo-scoped, Bento homepage (#156) |
| 2026-12-15 | Phase 4 added: dock-prod is emptied into single-purpose VMs (`edge`, `auth`), Talos and pve-nas, then retired; Athena is the bastion for the cluster. Phase 3's "dock-prod as cattle" is superseded |
| 2026-12-17 | Phase 5 added: the remaining gaps (upgrades and patching still started by hand, policies and host config only reported, pod traffic and git access not encrypted, no off-site copy, no runtime or tracing view), each with what closes it and what it waits on. Trivy Operator (#742) and Reloader (#743) done the same day |
| 2026-12-18 | Done: OS updates on the VMs monthly (#772), host drift check running nightly, Hubble egress metrics merged (#771, waits on a `cilium` sync), the restore canary passing (#773). Found: pve-srv-3's NVMe is slow at small synced writes, behind cp2's etcd alert (note on #397); Alertmanager without a login (#776) |
| 2026-12-18 | Security scan #798, first round: Gitea needs a login for everything, each machine with its own read-only one (H1); Pocket ID in front of Semaphore, TrueNAS and Synology, and dock-prod's old admin routes gone (H3); the monitor VM's plain Loki, Prometheus and Alertmanager ports closed (H5), and the Alertmanager gossip on mutual TLS; Pocket ID snapshots encrypted before they leave the auth VM (H6, part); HSTS at the edge |
| 2026-12-19 | Every app and every folder has a README; `apps/docker`, `apps`, `docs`, `network`, `storage`, `proxmox` and the cluster's platform got an index; the cluster's README says how it works now, the first lab's results went to history. Two restores drilled that never had been: Athena from its dumps, and an etcd snapshot |
| 2026-12-19 | Music player: Navidrome with our own front end (Encore) at music.hughboi.cc (`apps/docker/music`): the concert library, gapless, lossless or smaller copies, phone and TV |
| 2026-11-30 | Documentation check against the repo: a *State (2026-11-30)* line added under each item that is done, half done or decided differently. The table "Where things stand (2026-10-22)" is left as the record of that day |
| 2026-12-19 | setbook: a Posters tab: the posters made for single shows, gathered daily from four sources, matched to the shows attended, with the owner's collection (variant, number, price, photo). |
| 2026-12-19 | setbook: a memory book: your own photos and a note under each show, and a Memories tab of every night you've added to. Private to each account, location data dropped before upload |
| 2026-12-19 | Only their known callers may reach the cluster's Prometheus and Alertmanager, which have no login of their own (night checks, N3); Longhorn's UI was closed the same way (#825). Next: default-deny per platform namespace |
| 2026-12-19 | setbook moves to its own repository with `main` (production) and `staging`; a staging copy on Talos, image builds for both branches |
| 2026-12-20 | Music built on Talos beside the Docker copy (`apps/kubernetes/talos/apps/music`), TrueNAS library only; the show archive is reached through the edge route `nugs-api`, so its move to the torrent VM changes one target. Cutover steps in its MANUAL. Homepage: the Home / Tiles tab bar hidden |
| 2026-12-22 | Grateful Dead: a selector that picks the best lossless recording of each show from the Internet Archive (metadata only, nothing downloaded yet); the download waits for the big pool |
| 2026-12-22 | Wallos (subscription tracker) on Talos, `apps/kubernetes/talos/apps/wallos`: runs as a non-root user in a `restricted` namespace with its own start and scheduler scripts, GitHub update check left out |
| 2026-12-23 | The nugs archiver is built for the torrent VM, idle: a playbook (template `setup-nugs`) mounts Jellyfin's share, builds the downloader and runs its page and API on port 8767; its timers stay off until the switch (`nugs-state-copy`, then `setup-nugs` with `nugs_live=true`, then the edge routes). The login is in SOPS. Waits for the Synology shows to reach TrueNAS, with the music cutover |
| 2026-12-23 | TrueNAS dataset `The Archive/Wayback`: the untouched originals of ten years of personal data, owned by `hughboi`, encrypted by the pool's key, an SMB share and daily/weekly snapshots; locked read-only when the copying is done |
| 2026-12-23 | TrueNAS `chastr` is renamed `latchkey` (dataset, service user, SMB share, snapshot task): the dataset, users and SMB scripts get a `rename` step, so a rename is done in place and from git instead of by hand |
| 2026-12-23 | Liftr, a workout and body-weight log for one person (`apps/liftr`): Go and Postgres, a phone-first page that works offline, theme in `theme.css`/`custom.css`; built and tested, the Talos deployment comes next |
| 2026-12-24 | Liftr is deployed on Talos (`apps/kubernetes/talos/apps/liftr`, https://liftr.hughboi.cc behind Pocket ID): its own Postgres on Longhorn, the image built by the Semaphore template `liftr-image` and pulled with a read-only registry login, a Homepage tile; next are the goal wizard, the progress ladder, the Mealie link and the guides |
| 2026-12-24 | Liftr gets its full feature set: a goal helper (calorie and protein targets, a target weight and timeline checked against a healthy rate), a habit ladder and a strength ladder, double-progression suggestions with a lighter restart after a break, a plate calculator, a week meal plan linked to Mealie (recipes, nutrition per serving, its meal plan; `scripts/liftr-mealie-token.sh` links it, `allow-from-liftr` lets Liftr in), fourteen guides (getting back in, the weekly plan, progression, eating, technique, safety, recovery), a three-day Restart program seeded as routines, and CSV export |
| 2026-12-24 | Immich v4.0.1, home instance first: server and machine learning bumped from 3.4.x, a `/cache` volume added, machine learning on the v2 models. No database change needed (both databases already run VectorChord 0.4 or newer; Postgres 19 is optional and left for later). Fresh dumps of both instances were restored into throwaway containers and matched the live row counts before the change. immich-2 follows after home verifies. |
| 2026-12-24 | Immich home: smart search model `ViT-SO400M-16-SigLIP2-384__webli` (the most accurate in Immich's benchmark), set by `IMMICH_CONFIG_MACHINE_LEARNING_CLIP_MODEL_NAME` in git; machine-learning memory cap 6 to 8 GB. dock-prod memory 12 to 16 GB in `opentofu/vms` (applied, pending until the VM is stopped and started). Tested on home (10 photos) before immich-2. |
| 2026-12-24 | immich-2: v4.0.1 with the large smart-search model `ViT-SO400M-16-SigLIP2-384__webli` (set in git, tested on home first; it runs on the Arc via OpenVINO), a `/cache` volume, machine-learning cap 8 GB. Fresh dumps restored into throwaway containers matched the live counts beforehand. After the deploy: Smart Search > All re-embeds 46,317 photos, overnight. |
