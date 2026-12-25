---
tags: [area/gitops, type/reference]
---

> **This is a public snapshot of my private homelab repository** (last taken 2026-12-24 from commit `94f24507`). It holds what runs (Compose files, Kubernetes manifests, Ansible, OpenTofu, CI, scripts) and how it is built, with every secret, the security audits and the firewall layout left out. Some links point to files that stay private, and a few names are replaced: `immich-2` is a second, standalone Immich used to test the passed-through GPU. It is published automatically by `scripts/public-export.sh`; nothing is changed here directly, and issues and pull requests are not watched.

# Homelab

A self-hosted platform on Proxmox, run the way a small company would run its own: everything is defined in this repo, changes go through pull requests and CI, a merge to `main` is the deployment, and scheduled checks report when the live systems stop matching git. One person runs it, so the aim is that it rebuilds from code and tells me when something breaks.

## What runs where (2026-12-19)

| Host / VM | Address | What it runs |
|---|---|---|
| **pve-srv-1** (Proxmox, standalone) | `10.10.10.1` | The VMs below |
| ├ Athena (VM 108) | `10.10.10.8` | Docker, the management plane: **Gitea**, **Semaphore**, **BIND9** (internal DNS), the OpenTofu state, the docs site |
| ├ dock-prod (VM 110) | `10.10.10.10` | Docker, with the GPU: Jellyfin, both Immich, restic. Being emptied ([Roadmap Phase 4](docs/Roadmap.md)) |
| ├ runner (VM 111) | `10.10.10.11` | Docker: the Gitea Actions runner `hermes` (every CI job) |
| ├ monitor (VM 112) | `10.10.10.12` | Docker: the central monitoring (`apps/docker/monitoring`): **Prometheus**, **Alertmanager**, **Grafana**, **Loki**, uptime checks |
| ├ unifi (VM 113) | `10.10.10.13` | The UniFi controller |
| ├ edge (VM 114) | `10.10.10.14` | Docker: **Traefik**, the front door of every `*.hughboi.cc` name outside the cluster |
| ├ auth (VM 116) | `10.10.10.16` | Docker: **Pocket ID**, oauth2-proxy, **Vaultwarden** |
| ├ torrent (VM 910) | `10.10.90.10` | Docker: downloads, on a network of its own that reaches nothing inside |
| ├ TrueNAS (VM 105) | `10.10.10.5` / `10.10.40.5` | NFS: media, documents, restic, the Talos backups. The pool is at about 86% after the December clean-up; a 40 TB pool is on its way |
| ├ PBS (VM 106) | `10.10.10.6` / `10.10.40.6` | Proxmox Backup Server: backups of every VM, on two 8 TB disks |
| └ Tailscale gateway (VM 1000) | `10.10.80.10` | Subnet router: remote access to the management, Talos and server networks |
| **pve-srv-2/3/4** (mini PCs) | `10.10.10.2-4` | A separate Proxmox cluster of three ([bootstrap](bootstrap/README.md)) |
| └ **Talos cluster** (VMs 901-906, VLAN 30) | `10.10.30.51-53` control planes, `.61-63` workers, API VIP `.50`, LoadBalancer pool `.70-79`; a second card per node on the Storage VLAN 40 (`10.10.40.51-63`, Longhorn's backups only) | Kubernetes, built with OpenTofu ([opentofu/talos](opentofu/talos/README.md)), one control plane and one worker per mini PC: Argo CD, Cilium, Longhorn, cert-manager, ExternalDNS, Traefik on `10.10.30.71` (`*.talos.hughboi.cc`), kube-prometheus-stack, and about 15 apps. A rebuild is planned for December 2026 (VM IDs become 351-363) |

- **Where is what:** [apps](apps/README.md), [network](network/README.md), [storage](storage/README.md), [ansible](ansible/README.md), [opentofu](opentofu/README.md), [talos](talos/README.md), [proxmox](proxmox/README.md), [scripts](scripts/README.md); every page about them: [docs](docs/README.md).
- **Rebuild everything:** [docs/BUILD.md](docs/BUILD.md) (one-screen version: [docs/QUICKSTART.md](docs/QUICKSTART.md)).
- **Where this is going:** [docs/Roadmap.md](docs/Roadmap.md).
- **Everything that runs on a timer:** [docs/Schedules.md](docs/Schedules.md).
- **Alerts and notifications:** [docs/Notifications.md](docs/Notifications.md) (ntfy first, Discord second, healthchecks.io dead man's switch).
- **Backups:** [docs/Backup-Recovery.md](docs/Backup-Recovery.md).
- **Retired things** (k3s, Packer, Wazuh, CrowdSec, Authentik, Gatus, …): [docs/_sunset](docs/_sunset/index.md).

---

## Principles

**Everything is code.** VM provisioning, Talos machine configs, Kubernetes manifests, Docker services, DNS records, firewall rules, the Tailscale policy, backup jobs and retention: all in git. A setting that only exists in a web UI is a bug to fix.

**Git is the truth, and it is checked.** A merge to `main` deploys. An hourly drift check compares the live UniFi and Tailscale settings, the DNS records, the Proxmox and PBS jobs and the OpenTofu plans (bootstrap, vms, talos) with git and alerts when they differ.

**Separation of planes.** VLANs keep management, storage and workload traffic apart. A compromised container can't reach management or storage.

**Least privilege.** Every automation has a login of its own that can do its one job: CI reads but cannot change, the Proxmox hosts can write backups but not delete them, and only Semaphore on Athena holds the keys that change things.

**Secrets never touch git unencrypted.** SOPS + age everywhere; the three keys that can decrypt live on Athena, on the Mac and in the cluster, not in CI.

---

## How a change gets live

```text
Mac (write, review)  →  pull request  →  CI on Gitea Actions (checks, and a "plan" where there is one)
                                            │ merge to main
                                            ▼
                          Gitea Actions decides WHEN  →  Semaphore on Athena does the work (it holds the SSH key and the SOPS key)
                                            │
        Docker services (sops-deploy)  ·  Tailscale policy and DNS  ·  scheduled playbooks
                          Talos cluster: Argo CD pulls from main by itself
```

| What | Defined in | Checked on a PR | Gets live by |
|---|---|---|---|
| Docker services | `apps/docker/<service>/` | Compose config, SOPS coverage, Trivy | Deploy on merge through Semaphore, with a health gate ([details](docs/6-docker/Deploy-On-Merge.md)) |
| Talos cluster apps and platform | `apps/kubernetes/talos/` | Kustomize build + kubeconform | Argo CD |
| DNS records of `hughboi.cc` | `network/dns/` | - | Apply on merge through Semaphore (signed updates to BIND) |
| Tailscale policy, devices, DNS | `network/tailscale/` | Tailscale validates the policy; the log shows what a merge would change | Policy and DNS: apply on merge through Semaphore. Device tags: `scripts/tailscale-devices.sh --apply` from the Mac |
| UniFi networks, firewall, DHCP, Wi-Fi, fixed IPs | `network/unifi/` | - | Firewall: apply on merge through Semaphore. The rest: `scripts/unifi-*.sh --apply` from the Mac |
| Proxmox backup jobs, PBS retention, verify and garbage collection | `proxmox/` | JSON is valid | Backup jobs: apply on merge through Semaphore. PBS jobs: `scripts/pbs-jobs.sh --apply` from the Mac |
| Host configuration | `ansible/playbooks/` | ansible-lint and syntax | Semaphore templates (in git: `ansible/semaphore/templates.json`), by hand or on a schedule |
| VMs | `opentofu/bootstrap` (Athena), `opentofu/vms` (pve-srv-1), `opentofu/talos`, `opentofu/pbs` | fmt + validate | `scripts/tofu.sh <folder> apply` from the Mac (`talos` from Athena: the workers' Talos API accepts only Management); an hourly drift plan; state in Postgres on Athena, encrypted ([opentofu/README.md](opentofu/README.md#state)) |
| Alert rules, dashboards | `apps/docker/monitoring/`, `apps/kubernetes/talos/platform/monitoring/` | promtool | With their service |

Routine jobs run from the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`) (weekly: image prune, disk health, SSH baseline, snapshot prune; monthly: audits, inventories, Lynis, Postgres maintenance) or from systemd timers that playbooks install on the hosts (backups, dumps, the drift check). Nothing runs from plain cron. [docs/Schedules.md](docs/Schedules.md) lists every one of them, generated by `scripts/schedules.sh`.

**CI** (`.gitea/workflows/ci.yaml`, on the runner `hermes`, its own VM since 2026-12-03: [apps/docker/gitea-runner](apps/docker/gitea-runner/README.md)) only runs the jobs whose files changed: YAML lint, kubeconform, OpenTofu format and validate, Ansible lint, ShellCheck (and that every script is in the index), Compose config, gitleaks, Trivy, SOPS coverage, the docs build, Prometheus rules and JSON files, and the Tailscale plan. One required status, `All checks passed`; a failed run pings ntfy `/ci`.

**Renovate** (`renovate.json`) opens update PRs weekly for container images, Helm charts, Talos, Cilium, OpenTofu providers, Ansible collections and CI actions. Patch and digest updates merge and deploy themselves after green CI; core infrastructure, databases and majors wait for me ([docs/Renovate.md](docs/Renovate.md)).

**GitHub** holds two copies, neither of which takes changes. `itshughboi/homelab-mirror` is private and complete (history and encrypted secrets): Gitea pushes to it, a check on Athena alerts when it falls behind or turns public (`ansible/playbooks/backup/repo-mirror-check`), and it is what a rebuild starts from. `itshughboi/homelab` is the public showcase: a weekly filtered snapshot without secrets, network policy or audits (`public/`).

---

## Deployment routes

A service runs on **Docker** (dock-prod or Athena) or on **Talos** (the cluster on the mini PCs). Both run side by side under the same domain; [docs/Deployment-Routes.md](docs/Deployment-Routes.md) helps choose per service. Guides: [Docker](docs/6-docker/index.md), [Talos](docs/9-talos/index.md).

**Staying on Docker, with real reasons:**

| Service | Why it stays on Docker |
|---|---|
| Jellyfin | GPU transcoding: the Intel Arc A380 is passed through to dock-prod. The mini PCs only have AMD Radeon iGPUs, benchmarked as a real downgrade for concurrent 4K/HDR transcoding. |
| Immich | Uses the Arc GPU too (transcoding, ML), and the photo libraries are large and on TrueNAS. Two instances: `immich.hughboi.cc` and `immich-2.hughboi.cc`. |
| Restic | Backs up dock-prod's own filesystem, so it has to run on that host. |
| UniFi | Core network management: not the place to pilot migrations. |
| Vaultwarden | The real vault, used by every client; passwords stay on the proven tier. |
| Traefik, BIND9, Gitea, Semaphore, Pocket ID, ntfy, AdGuard, monitoring | Foundations: reverse proxy, DNS, git, deploys, SSO, notifications, alerting. They must work when the cluster doesn't ([Roadmap Phase 3](docs/Roadmap.md#phase-3-docker-down-to-its-essentials)). |

**On Talos:** adguard, atuin, ezbookkeeping, fasten-health, freshrss, hoarder, homepage, mealie, paperless-ngx, romm, searxng, syncthing (ntfy, pocket-id and home-assistant retired from the cluster 2026-12-02). Most are fresh instances that prove the app runs there; production data stays on Docker until an app is deliberately migrated (RomM was, on 2026-12-09). Status per app: [apps/kubernetes/talos/README.md](apps/kubernetes/talos/README.md) and [docs/9-talos/11-Apps.md](docs/9-talos/11-Apps.md).

---

## Repository layout

```text
homelab/
├── apps/
│   ├── docker/              # one folder per Docker Compose service (+ deploy-targets.txt, _sunset/)
│   └── kubernetes/talos/    # the Talos cluster: argocd/, platform/, apps/ (see its README)
├── network/
│   ├── unifi/               # networks, firewall, DHCP, Wi-Fi, fixed IPs as files
│   ├── tailscale/           # policy, devices, DNS as files
│   └── dns/                 # the static records of hughboi.cc as a file
├── proxmox/                 # backup jobs (Proxmox) and retention, verify, garbage collection (PBS)
├── ansible/                 # one inventory, playbooks/ (index in its README), semaphore/ (the task templates)
├── opentofu/                # OpenTofu: bootstrap/ (Athena), vms/ (pve-srv-1), talos/ (the cluster's VMs), pbs/ (PBS from code)
├── talos/                   # Talos machine configs and lab scripts
├── bootstrap/               # Proxmox install: USB stick + answer server
├── scripts/                 # every script, with an index in its README that CI enforces
├── .gitea/workflows/        # CI and apply on merge, scheduled jobs, Renovate
└── docs/                    # numbered sections 1-9, BUILD.md, Roadmap.md, Schedules.md, …
```

---

## Security

| Layer | How |
|---|---|
| Edge | UniFi firewall + IPS; rules in git (`network/unifi/firewall.yaml`) |
| Remote access | Tailscale only, through one subnet router; the policy is in git and tested by Tailscale on every PR |
| Ingress | Traefik (one on dock-prod, one in the cluster) |
| Certificates | Let's Encrypt via Cloudflare DNS-01; expiry is monitored for every UI |
| Identity | Pocket ID (OIDC, passkeys) for everything that supports it; in the cluster, oauth2-proxy puts it in front of UIs that don't ([15 · SSO](docs/9-talos/15-SSO.md)). `root` stays as the emergency login |
| SSH | Keys only on every host, re-applied weekly (`ansible/playbooks/ubuntu/ssh-baseline`) |
| Secrets | SOPS + age; in the cluster decrypted by Argo CD (KSOPS). Passwords and recovery material: Vaultwarden ([checklist](docs/5-security/Vaultwarden-Checklist.md)) |
| Automation logins | One per job, least privilege: read-only clients for CI and the drift check, write clients only in SOPS on Athena |
| Backups | The Proxmox hosts can write to PBS but not delete; PBS decides what is kept |
| Audits | Monthly: users, listening ports, SSH config, Lynis |
| Detection | None in the cluster yet (Wazuh retired); candidates: Tetragon or Falco, Trivy Operator ([Audit](docs/audits/Audit-2026-12.md)) |

---

## DNS

**One domain, `hughboi.cc`, for everything.** Each service's record points at whichever Traefik serves it: dock-prod's (`10.10.10.10`), or the cluster's (`10.10.30.71`, where lab instances use `*.talos.hughboi.cc`). Migrating a service is one DNS record change.

BIND9 on Athena is authoritative for `hughboi.cc`; its static records are `network/dns/hughboi.cc.tsv` (five-minute lifetime, applied on merge), and the cluster's ExternalDNS adds `*.talos`. Today the server networks (Management, Talos, Tailscale) ask BIND9 directly and the others ask Quad9; over Tailscale, MagicDNS sends `hughboi.cc` to BIND9. Planned: the home network goes through two AdGuard instances (one on Docker, one in the cluster, configured from git) that forward `hughboi.cc` to BIND9, while IoT and Guest stay pinned to Quad9 with everything else blocked. Details: [docs/1-networking/DNS-Design.md](docs/1-networking/DNS-Design.md).

---

## Storage and backups

| Tier | Backend | Used for |
|---|---|---|
| NFS | TrueNAS | Media and large datasets (Jellyfin, Immich, Paperless, Tube Archivist, RomM), restic |
| Local disk | dock-prod | Named Docker volumes for app state |
| Block | Longhorn | Talos app volumes, 2 replicas |

| What | How | Kept |
|---|---|---|
| Athena, dock-prod, the gateway (whole VMs) | PBS, daily 04:30 (gateway weekly) | 7 daily, 8 weekly, 12 monthly, 1 yearly |
| The six Talos nodes (whole VMs, Longhorn disks included) | PBS, daily 05:30, own namespace | 7 daily, 4 weekly |
| dock-prod's data, database dumps, Vaultwarden, Pocket ID | restic and per-app jobs on systemd timers, several with a test restore every run | see [Backup-Recovery](docs/Backup-Recovery.md) |
| Proxmox host configuration | nightly, encrypted | see there |
| Talos app volumes and etcd | Longhorn backups and age-encrypted etcd snapshots to TrueNAS, nightly, over each node's VLAN 40 card | Longhorn 7 daily, etcd 14 days |

Every backup reports a success timestamp; Prometheus alerts when one fails, goes stale or stops reporting. Waiting for the 40 TB pool: a second copy of PBS on TrueNAS, and encrypted PBS backups. Not off-site yet ([#496](https://gitea.hughboi.cc/hughboi/homelab/issues/496)).

---

## Bootstrap order

A full rebuild from bare metal, in short ([docs/BUILD.md](docs/BUILD.md) has the steps):

```text
 1. Network       → VLANs, firewall, DHCP, Wi-Fi from network/unifi/ (scripts/unifi-*.sh)
 2. pve-srv-1     → Proxmox from its own ISO; repos, network bridges by hand, ssh-baseline, GPU passthrough
 3. Mini PCs      → Proxmox via USB stick + answer server (bootstrap/README.md); pvecm cluster
 4. VM template   → OpenTofu tokens; opentofu/vms builds template 9026 (and the VMs)
 5. Storage       → TrueNAS + PBS; PBS logins, backup jobs and retention from proxmox/
 6. Athena        → restore from PBS, or build + setup-athena; age key; Gitea; Semaphore (templates from git)
 7. dock-prod     → restore from PBS; services in order via sops-deploy; alerting
 8. Tailscale     → the gateway playbook; policy, devices and DNS from network/tailscale/
 9. Talos         → opentofu/talos (VMs + Talos) → bootstrap.sh (Cilium) → Longhorn → Argo CD (docs/9-talos)
10. Backups       → prove a restore works (docs/Backup-Recovery.md)
```

---

## Key files

| File | Purpose |
|---|---|
| `docs/BUILD.md` | The rebuild guide, phase by phase |
| `docs/Roadmap.md` | What's planned, in order |
| `docs/Schedules.md` | Every timer, generated |
| `docs/Backup-Recovery.md` | What is backed up, where, and how to restore |
| `docs/9-talos/` | Talos runbook: build, operations, disaster recovery, troubleshooting |
| `docs/Deployment-Routes.md` | Docker or Talos: which route for which service |
| `docs/Writing-Docs.md` | What goes in a README, a `MANUAL.md` and `docs/history/`, and the CI checks that keep them current |
| `docs/history/` | Why things changed: overhauls, incidents, migrations ([index](docs/history/README.md)) |
| `docs/audits/` | Every audit, newest first ([index](docs/audits/README.md)): findings, status, next steps |
| `docs/1-networking/Network-Map.md` | The network from the internet to a pod, with measurements |
| `scripts/README.md` | Index of every script and what it changes |
| `ansible/README.md`, `ansible/semaphore/README.md` | Inventory, playbooks, and how they are run and scheduled |
| `apps/kubernetes/talos/README.md` | Per-app results on the Talos cluster |
| `apps/docker/*/README.md` | Per-service setup, secrets and deployment notes |
| `network/unifi/README.md`, `network/tailscale/README.md` | The network and tailnet as files |
| `.gitea/workflows/` | CI and apply on merge, scheduled jobs, Renovate |
