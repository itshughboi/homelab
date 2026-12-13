# 8. GitOps

**GitOps** means git is the source of truth: you change something with a pull request, and
automation makes the running system match what was merged. Nothing is changed by hand.

> ▸ **Build order:** [BUILD.md](../BUILD.md) **Phase 9**: GitOps comes up with the Talos cluster;
> this folder is the overview. The Argo CD runbook is [9-talos/09](../9-talos/09-GitOps-ArgoCD.md).

> [!TIP] Making a change? See **[Workflow.md](Workflow.md)**: the branch → PR → merge → deploy
> flow, what gets validated where (CI vs runtime), and how to roll back with `git revert`.

| Page | What |
| --- | --- |
| [Workflow.md](Workflow.md) | Branch → PR → CI → merge → deploy, and rollback |
| [sops-secrets.md](sops-secrets.md) | Secrets in git: SOPS + age, all nine `.sops.yaml` rules, keys, rotation |
| [9-talos/09-GitOps-ArgoCD.md](../9-talos/09-GitOps-ArgoCD.md) | Argo CD on the Talos cluster: layout, sync waves, bootstrap, troubleshooting |
| [6-docker/Deploy-On-Merge.md](../6-docker/Deploy-On-Merge.md) | How a merge deploys a Docker service |
| [Renovate.md](../Renovate.md) | The bot that opens (and mostly merges) version updates |

---

## How a merge reaches the running system

```
PR merged to main in Gitea (CI green: lint, kubeconform, gitleaks, Trivy, SOPS coverage)
 ├─ apps/docker/<service>/ changed ──► CI green ──► merge-watch on Athena ──► Semaphore sops-deploy / bind9-deploy
 │                                      (apps/docker/deploy-targets.txt says host + mode)
 ├─ network/, proxmox/ jobs changed ──► CI green ──► merge-watch on Athena ──► Semaphore
 │                                      (scripts/apply-on-merge.sh: tailscale-apply, dns-records, unifi-apply, proxmox-jobs)
 └─ apps/kubernetes/talos/ changed ──► Argo CD on the Talos cluster notices (Gitea webhook: seconds; poll: ~3 min)
                                        ──► renders Kustomize/Helm, decrypts SOPS (KSOPS), applies

Renovate (Gitea Actions) opens version-bump PRs; safe ones merge themselves after CI ──► same paths
```

| Route | What deploys it | Secrets decrypted by |
| --- | --- | --- |
| Docker (Athena, dock-prod) | Semaphore, triggered by the merge ([Deploy-On-Merge](../6-docker/Deploy-On-Merge.md)) | Semaphore on Athena (homelab age key) |
| Talos cluster | **Argo CD** in the cluster | Argo CD's repo-server via KSOPS (cluster age key) |

The k3s route (its own Argo CD, Sealed Secrets) was never built: [retired](../_sunset/7-k3s/index.md).

---

## Argo CD (Talos)

Argo CD runs **inside the Talos cluster** and keeps it matching
`apps/kubernetes/talos/`. Full runbook: [9-talos/09](../9-talos/09-GitOps-ArgoCD.md).

| | |
| --- | --- |
| UI | https://argocd.talos.hughboi.cc (log in via Pocket ID; group `admin` = Argo CD admin, [9-talos/15](../9-talos/15-SSO.md)) |
| Repo | `http://10.10.10.8:3000/hughboi/homelab.git`: Gitea **by IP**, so Argo CD doesn't depend on Traefik, DNS or certificates (which it manages itself) |
| Credentials | Read-only Gitea token, as the repository Secret `apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml` |
| Sync policy | `automated` with `prune` and `selfHeal` (manual changes are put back), except **Cilium**: manual sync |

### App of apps

One Application is applied by hand, once: `apps/kubernetes/talos/argocd/root.yaml`. It syncs
`argocd/apps/`, which holds one Application per platform component plus an **ApplicationSet** that
makes one Application per folder in `apps/kubernetes/talos/apps/`.

```
apps/kubernetes/talos/argocd/root.yaml
    → argocd/apps/project.yaml            AppProject "talos" (guard rails)
    → argocd/apps/cilium.yaml, longhorn.yaml, traefik.yaml, …   one per platform component
    → argocd/apps/platform-config.yaml    kustomize build of platform/
    → argocd/apps/apps.yaml               ApplicationSet: one Application per apps/<folder>
         → apps/kubernetes/talos/apps/adguard/     → Application "adguard"
         → apps/kubernetes/talos/apps/<new-app>/   → Application "<new-app>" (automatic)
```

**Add an app:** create `apps/kubernetes/talos/apps/<name>/` with a `kustomization.yaml`
([9-talos/11](../9-talos/11-Apps.md)), merge. Nothing to register. Success looks like: the app
shows **Synced** and **Healthy** in the Argo CD UI within a few minutes.

### Useful commands

```sh
kubectl -n argocd get applications            # every app: sync + health status
kubectl -n argocd get applications -w         # watch them settle after a merge
```

Roll back by reverting the merge in git (`git revert`), not in Argo CD: Argo CD applies whatever
`main` says.

A Gitea webhook tells Argo CD about every push to `main` (since 2026-10-25), so a merge shows up within seconds; the ~3-minute poll is the fallback. See [9-talos/09](../9-talos/09-GitOps-ArgoCD.md#gitea-webhook-instant-sync).

---

## Secrets {#secrets-in-kubernetes}

Secrets are committed **encrypted** with SOPS + age; plaintext never is. The `.sops.yaml` rules,
the keys, the Docker workflow and rotation are on one page: **[sops-secrets.md](sops-secrets.md)**.
On the Talos cluster, Argo CD decrypts them in-cluster with KSOPS:
[9-talos/08](../9-talos/08-Secrets-SOPS.md). There is no Sealed Secrets.

### Git rules (non-negotiable)

The **plaintext** name is gitignored; the **`.sops`** name is committed. From `.gitignore`:

```gitignore
# Plaintext secrets: never commit
.env
*.env
secrets.yaml
*.tfvars
*.key
*.pem
terraform.tfstate

# SOPS-encrypted counterparts ARE safe to commit
!*.env.sops
!*.sops
!*.sops.yaml
!*.sops.tfvars
```

> [!DANGER]
> **If a plaintext secret touches git history, assume it is compromised.** Rotate it, even if you
> delete the file in the same commit. gitleaks runs as a pre-commit hook and in CI
> ([5-security](../5-security/index.md)).

---

## Renovate

Live since 2026-10-22: `.gitea/workflows/renovate.yaml` runs twice a day as the Gitea user
`renovate-bot`, opens new PRs on Mondays, and merges patch/digest updates itself once CI is green.
Majors, and Talos/Cilium/Argo CD platform charts, wait for you. Details: [Renovate.md](../Renovate.md).

---

## GitHub mirror

Gitea is primary. `itshughboi/homelab-mirror` on GitHub is a private, complete, read-only copy, pushed by Gitea (Repository Settings → Mirror → Push Mirror). Push to Gitea; GitHub follows. Athena checks every six hours that it has followed and is still private (`ansible/playbooks/backup/repo-mirror-check`). The public `itshughboi/homelab` is something else: a weekly filtered snapshot (`public/`, `.gitea/workflows/public-mirror.yaml`).

---

## Secret rotation checklist (annual)

**SOPS / age:**
- [ ] age keys: confirm the homelab key's Vaultwarden backup is current; rotate a key with
  `sops updatekeys` ([sops-secrets.md → Key rotation](sops-secrets.md#key-rotation-and-recovery))
- [ ] The cluster age key (`argocd/sops-age`): only if compromised; it's re-created from
  `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml`

**Tokens:**
- [ ] Argo CD's read-only Gitea token (`bootstrap/homelab-repo.sops.yaml`)
- [ ] Renovate's Gitea token (Actions secret `RENOVATE_TOKEN`)
- [ ] Proxmox API token (`terraform@pve`)
- [ ] TSIG key (BIND9 dynamic updates: ExternalDNS on Talos, `scripts/dns-records.sh`)
- [ ] Cloudflare API tokens (Traefik on Docker / cert-manager on Talos / the Proxmox and PBS ACME plugin)
- [ ] Tailscale auth keys
- [ ] PBS datastore credentials

Semaphore itself has no schedules: the scheduled jobs are started by the scheduled-jobs timers on Athena (`ansible/semaphore/scheduled-jobs.tsv`), and none of them is a rotation reminder, so use a Gitea issue as the yearly reminder.
