---
tags: [area/gitops, type/readme]
reviewed: 2026-12-18
---

# 8. GitOps

**GitOps** here means: git is the only way anything changes. You change a file in a pull request, CI checks it, the merge is the deployment, and automation makes the running system match `main`. A setting that exists only in a web UI is a bug to fix, and scheduled drift checks report when a live system stops matching git.

> ▸ **Build order:** [BUILD.md](../BUILD.md), Phase 9: Argo CD comes up with the Talos cluster; everything else in this section works from Athena's first day.

| Page | What |
|---|---|
| [Workflow.md](Workflow.md) | Making a change: branch, PR, CI, merge, rollback |
| [git-tips.md](git-tips.md) | The two remotes, sparse checkout and other git notes |
| [sops-secrets.md](sops-secrets.md) | Secrets in git: SOPS and age, the keys, the twelve rules, making and changing secrets |
| [9-talos/09](../9-talos/09-GitOps-ArgoCD.md) | Argo CD on the Talos cluster |
| [6-docker/Deploy-On-Merge.md](../6-docker/Deploy-On-Merge.md) | How a merge deploys a Docker service |
| [Renovate.md](../Renovate.md) | The bot that opens, and mostly merges, version updates |
| [Deployment-Routes.md](../Deployment-Routes.md) | Docker or Talos: which route a service takes |

## How a merge reaches the running system

```
PR to main in Gitea ── CI (.gitea/workflows/ci.yaml, only the jobs whose files changed) ── one required status "All checks passed"
                                                       │ merge
 ├─ apps/docker/<service>/ ─────────────► merge-watch on Athena waits for CI on main ─► Semaphore: sops-deploy / bind9-deploy, health gate
 │                                        (apps/docker/deploy-targets.txt: which host, which mode)
 ├─ network/, proxmox/ jobs, CI image ──► merge-watch ─► Semaphore: dns-records, tailscale-apply, unifi-apply, proxmox-jobs, ci-image
 │                                        (scripts/apply-on-merge.sh maps files to templates)
 └─ apps/kubernetes/talos/ ─────────────► Argo CD in the cluster (Gitea webhook: seconds; poll: about 3 min)
                                          renders Kustomize/Helm, decrypts SOPS with KSOPS, applies, prunes, self-heals
```

| Route | What deploys it | Secrets decrypted by |
|---|---|---|
| Docker (Athena, dock-prod, the single-purpose VMs) | Semaphore on Athena, started by merge-watch | Semaphore (homelab age key) |
| Talos cluster | Argo CD in the cluster | Argo CD's repo-server with KSOPS (cluster age key) |
| Network, DNS, Proxmox jobs | Semaphore, started by merge-watch | Semaphore (homelab age key) |
| Everything else (OpenTofu, TrueNAS, UniFi other than the firewall, Tailscale devices) | A script from the Mac with `--apply`, after reading its plan | the Mac key |

Renovate (Gitea Actions, twice a day) opens version-bump PRs; patch and digest updates merge themselves after green CI and then take the same paths.

## Is it still true? Drift checks

Git is checked against the live systems, not just trusted:

- **Hourly, on Athena:** `scripts/config-drift.sh` compares UniFi, Tailscale, DNS records, the Proxmox and PBS jobs and the OpenTofu plans with git; a difference that stays alerts (`ConfigDrift`, `apps/docker/monitoring/prometheus/rules/drift.yaml`).
- **Continuously, in the cluster:** Argo CD self-heals every app except Cilium, and alerts when one stays out of sync (`ArgoCdAppOutOfSync`).
- **Not yet:** the hosts' own configuration against the playbooks (#481), and TrueNAS against `storage/truenas/`.

## Argo CD in one paragraph

Argo CD runs inside the Talos cluster and keeps it matching `apps/kubernetes/talos/`. One Application is applied by hand, once (`argocd/root.yaml`); it syncs `argocd/apps/`: one Application per platform component and an ApplicationSet that makes one Application per folder in `apps/`. Adding an app is adding a folder. It reads git from Gitea by address (`http://10.10.10.8:3000`) with a read-only token, so it doesn't depend on the edge proxy, DNS or certificates; that path is unencrypted, a known gap (S-09, [Roadmap](../Roadmap.md)). Sign-in: https://argo.hughboi.cc with Pocket ID. Everything else: [9-talos/09](../9-talos/09-GitOps-ArgoCD.md).

## Secrets

Committed encrypted with SOPS, never in plaintext: [sops-secrets.md](sops-secrets.md). The plaintext names (`.env`, `secrets.yaml`, `*.key`, `*.pem`) are in `.gitignore`, gitleaks runs as a pre-commit hook (`scripts/install-hooks.sh`) and in CI, and a secret that ever reaches git history is replaced, even if the same commit deleted it. When each secret was last replaced and when it is due: `docs/5-security/rotation.tsv`, checked hourly (`SecretRotationDue`); the Proxmox and PBS logins are replaced automatically every quarter.

## Copies on GitHub

Gitea is the only place changes are made. `itshughboi/homelab-mirror` on GitHub is a private, complete push mirror (Gitea pushes it; Athena checks every six hours that it is current and still private, `ansible/playbooks/backup/repo-mirror-check`): it is what a rebuild starts from if Athena is gone. `itshughboi/homelab` is the public showcase, a weekly filtered snapshot without secrets, network policy or audits (`public/`, `.gitea/workflows/public-mirror.yaml`).
