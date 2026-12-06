# Deployment routes: Docker or Talos

A service in this homelab runs one of two ways: **Docker** (Compose on a VM) or **Talos**
(Kubernetes). Both run side by side under the same domain. This page helps you decide which route
a service takes, and points at that route's guide.

(k3s was a third route, designed but never built; its record is in
[_sunset/7-k3s](_sunset/7-k3s/index.md).)

| | **Docker** (Compose) | **Talos** |
|---|---|---|
| What it is | Containers on one VM, managed with Docker Compose | Kubernetes on Talos Linux: an immutable OS managed only through an API (no SSH) |
| Where | `dock-prod` (production services), Athena (management: DNS, Git, Semaphore) | 6 VMs on the mini PCs pve-srv-2/3/4 (3 control planes, 3 workers, VMs 901-906, VLAN 30), one control plane + one worker per mini PC, built with OpenTofu (`terraform/talos`) |
| Survives a host or VM going down | No (single VM; containers restart) | Yes, a VM or one mini PC (3 control planes on 3 hosts, Talos VIP, Cilium L2) |
| Ingress | Traefik on dock-prod, `10.10.10.10` | Traefik on Cilium `10.10.30.71` (lab copies on `*.talos.hughboi.cc`) |
| Storage | Docker volumes and bind mounts on dock-prod, NFS from TrueNAS | Longhorn on worker data disks. Its nightly backups to TrueNAS are paused since 2026-11-30 until the new pool is in; a daily PBS backup of the whole VMs stands in ([Backup-Recovery](Backup-Recovery.md)) |
| Secrets | SOPS + age `.env.sops`, decrypted at deploy time | SOPS + age in git, decrypted in-cluster by Argo CD (KSOPS) |
| How changes are deployed | Merge to main → Gitea workflow → Semaphore → Ansible `sops-deploy`, per changed service ([Deploy on merge](6-docker/Deploy-On-Merge.md)) | Merge to main → Argo CD syncs (GitOps) |
| Version updates | Renovate PRs; patch/digest merge themselves after green CI ([Renovate](Renovate.md)) | Same |
| OS underneath | Ubuntu (SSH, apt, unattended security updates) | Talos: no shell, upgraded as a whole image (by hand today) |
| Pod networking | Docker bridges | Cilium (eBPF, native routing), Hubble |
| Monitoring and alerts | Central stack on dock-prod (`promgraftail`: Prometheus, Alertmanager, Grafana, Loki, blackbox uptime checks) | The cluster's Prometheus evaluates its own rules and sends alerts and metrics to the central stack; the cluster's Alertmanager runs the same config as the central one, as an HA pair ([Notifications](Notifications.md)) |
| State (2026-11) | **Production**: every live service runs here | **Lab**: apps run as fresh, empty instances; data stays on Docker until an app is migrated |
| Guide | [6 · Docker](6-docker/index.md) | [9 · Talos](9-talos/index.md) |

## Choosing a route

Work down the questions; the first one that applies usually decides.

1. **Does the service need specific hardware or the host itself?** A passed-through GPU (the Intel
   Arc A380 is in dock-prod), USB devices, host networking quirks → **Docker**, until a cluster has
   a node with that hardware.
2. **Does everything else depend on it?** DNS (BIND9), Git (Gitea), the reverse proxy, the identity
   provider (Pocket ID), the password manager, alerting → keep it **outside the cluster** (Docker
   on Athena/dock-prod). A cluster outage must never take down the tools you need to repair it.
3. **Should it survive a VM or host going down?** → **Talos**. The cluster is spread over the three mini PCs, so it survives one of them going down. It still needs pve-srv-1 for DNS, Git, SSO and backups ([Dependency-Map](Dependency-Map.md)).
4. **How much do you want to look after?** Docker: the fewest moving parts. Talos: Kubernetes
   only; the OS can't drift because it can't be changed by hand.

| If you want… | Take |
|---|---|
| A service running reliably with the least effort | Docker |
| The GPU (Jellyfin transcoding, Immich ML) | Docker (today) |
| DNS, Git, Traefik, SSO, passwords, alerting: the foundations | Docker (outside the cluster) |
| To survive a node failure, and run Kubernetes the way platform teams do (immutable OS, GitOps, eBPF) | Talos |
| To experiment without touching production | Talos lab (`*.talos.hughboi.cc`) |

## Where services run today, and why

- **Docker (production):** every live service. Some stay by design (Roadmap Phase 3): BIND9,
  Gitea and Semaphore (Athena), the CI runner (its own VM); Traefik, Pocket ID, Vaultwarden, ntfy, AdGuard
  (dock-prod); Jellyfin and Immich while they need the Arc GPU. Reasons per service: the root
  [README](../README.md).
- **Talos (lab):** fresh instances of 15 apps (`apps/kubernetes/talos/apps/`), which proves each one runs there. An app's data
  moves over only when you decide to migrate it.

## Running both at once

- **One domain.** Each service's DNS record points at whichever Traefik serves it: dock-prod
  (`10.10.10.10`) or Talos (`10.10.30.71`). Moving a service is one DNS record change.
- **One repo, one tree per route:** `apps/docker/` and `apps/kubernetes/talos/` (+ `talos/` for
  the machine configs), so each route can change without breaking the other.
- **Shared foundations:** BIND9 (DNS for everything), TrueNAS (NFS), Gitea (git), Pocket ID (SSO)
  and the central monitoring on dock-prod, which watches both routes with uptime checks.
- **Never two writers on one dataset.** When a service moves, stop the old copy before the new
  one gets the data.

## Moving a service between routes

| From → to | How |
|---|---|
| Docker → Talos | [9 · Talos, 11.7](9-talos/11-Apps.md#117-move-an-app-from-docker) |

## Which docs belong to which route

| Area | Docker | Talos |
|---|---|---|
| Guide | [6-docker](6-docker/index.md) | [9-talos](9-talos/index.md) |
| Config in the repo | `apps/docker/<service>/` | `apps/kubernetes/talos/`, `talos/` |
| Secrets | [8-gitops/Secrets_SOPS](8-gitops/Secrets_SOPS.md) | [9-talos/08-Secrets-SOPS](9-talos/08-Secrets-SOPS.md) |
| Shared by both | Networking ([1](1-networking/README.md), [Network-Map](1-networking/Network-Map.md)), Proxmox ([2](2-proxmox/index.md)), Athena ([3](3-athena/index.md)), storage ([4](4-storage/index.md)), security ([5](5-security/index.md)), GitOps ([8](8-gitops/index.md)) | |
