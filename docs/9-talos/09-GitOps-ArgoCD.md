---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 9. GitOps: Argo CD

Goal: the cluster runs **exactly what's in git**. You change things with pull requests; Argo CD applies them; anything changed by hand is put back.

> **Status:** live. Argo CD runs this cluster from git since 2026-10-21 (auto-sync), with KSOPS decrypting secrets in-cluster. `apps/kubernetes/talos/deploy.sh --direct` / `apps.sh` remain the break-glass way to apply the same files by hand (9.4).

## 9.1 Vocabulary

| Term | Meaning |
|---|---|
| **Application** | "Render this path/chart from git and keep this namespace matching it." Reports *Synced/OutOfSync* and *Healthy/Degraded* |
| **AppProjects** `talos` and `talos-apps` | Guard rails: which repos Applications may use, where they may deploy, which cluster-wide kinds they may create. `talos` is the platform (charts, cluster-wide config, the root app); `talos-apps` the app folders: only this repo, no platform namespace, and of the cluster-wide kinds only Namespace, PersistentVolume and Homepage's ClusterRole/Binding (audit S-09, 2026-12-16) |
| **ApplicationSet** | A template that *generates* Applications, here one per folder in `apps/` |
| **App of apps** | One root Application whose manifests are other Applications |
| **Sync** | Apply git's version to the cluster. `automated` = do it on every change; `selfHeal` = also undo manual changes; `prune` = delete what was removed from git |
| **Sync wave** | Order: lower waves apply and become healthy first (CRDs before the objects that use them) |
| **Multi-source** | A Helm chart from its repo + the values file from our repo (`$values/...`) |

## 9.2 The layout

```text
apps/kubernetes/talos/
├── argocd/
│   ├── root.yaml                 # the ONE Application applied by hand → syncs argocd/apps/
│   └── apps/
│       ├── project.yaml          # AppProjects "talos" (platform) and "talos-apps" (wave -10)
│       ├── cilium.yaml           # Helm apps: chart + $values from this repo
│       ├── longhorn.yaml  …      #   (one file per platform component)
│       ├── platform-config.yaml  # kustomize build of platform/ (issuers, routes, rules, secrets)
│       ├── cilium-config.yaml    # LoadBalancer pool + L2 policy
│       └── apps.yaml             # ApplicationSet: one Application per apps/<folder>
├── platform/<component>/values.yaml   # Helm values, read by the Helm apps
└── apps/<app>/                         # one Kustomize folder per app
```

The repo is reached at **`http://10.10.10.8:3000/hughboi/homelab.git`** (Gitea by IP): no dependency on Traefik, DNS or certificates, all of which Argo CD itself manages.

| Wave | Applications | Why this order |
|---|---|---|
| -10 | `project` | The platform apps and the root app belong to `talos`, the app folders to `talos-apps` |
| -5 | `cilium` (**manual sync**) | The network. Manual: a bad CNI change cuts off everything, Argo CD included |
| -4 | `cilium-config`, `longhorn`, `cert-manager` | Storage and certificate CRDs |
| -3 | `kube-prometheus-stack` | Monitoring CRDs (`ServiceMonitor`, `PrometheusRule`, …) used by later charts |
| -2 | `traefik`, `external-dns`, `argocd` (itself), `loki`, `blackbox` | Need the CRDs above |
| 0 | `platform-config` | Issuers, wildcard cert, routes, alert rules, Longhorn recurring jobs, the etcd-backup CronJob, dashboards, platform secrets |
| 1 | `alloy` | Reads the `alloy-config` ConfigMap from `platform-config` |
| 5 | `descheduler`, `headlamp`, `oauth2-proxy` | Nice-to-haves, and the Pocket ID login gate (chapter 15) |
| 10 | `talos-apps` (ApplicationSet) | All apps, after the platform is healthy |

Settings shared by the Applications: `automated: {prune, selfHeal}` (except Cilium), `ServerSideApply=true` (large CRDs, field ownership), `CreateNamespace=true`, retries with backoff, and `managedNamespaceMetadata` for namespaces that need `privileged` Pod Security (Longhorn, monitoring).

## 9.3 Bootstrap by hand

Shortcut: `apps/kubernetes/talos/deploy.sh` (steps 2–5).

**1. A read-only Gitea token for Argo CD.** Gitea → (best: a dedicated `argocd` user with *Read* access to the repo) → Settings → Applications → Generate New Token, scope **repository: Read**, nothing else. Store it as a repository Secret, encrypted to people only (`bootstrap/`):

```bash
read -rs "TOKEN?Gitea read token: "; echo
kubectl create secret generic homelab-repo -n argocd \
    --from-literal=url=http://10.10.10.8:3000/hughboi/homelab.git --from-literal=type=git \
    --from-literal=username=argocd --from-literal=password="$TOKEN" --dry-run=client -o yaml \
  | kubectl label --local -f - argocd.argoproj.io/secret-type=repository -o yaml \
  | sops -e --input-type yaml --output-type yaml \
      --filename-override apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml /dev/stdin \
  > apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml
unset TOKEN
```

(`secret.sh argocd-repo` does the same.) The label is how Argo CD recognises repository credentials.

**2. Namespace and the two bootstrap secrets** (the cluster's age key, the repo credential):

```bash
kubectl create namespace argocd
sops -d apps/kubernetes/talos/bootstrap/sops-age.sops.yaml    | kubectl apply -f -
sops -d apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml | kubectl apply -f -
```

**3. Install Argo CD:**

```bash
helm repo add argo https://argoproj.github.io/argo-helm && helm repo update argo
helm install argocd argo/argo-cd -n argocd --version 10.10.5 \
  -f apps/kubernetes/talos/platform/argocd/values.yaml --wait --timeout 10m
```

`platform/argocd/values.yaml`:

| Setting | Why |
|---|---|
| `configs.params.server.insecure: true` | TLS ends at Traefik (`argo.hughboi.cc`) |
| `configs.cm.kustomize.buildOptions: --enable-alpha-plugins --enable-exec --load-restrictor LoadRestrictionsNone` | Lets Kustomize run the KSOPS generator, and lets `platform/` read the dashboards and Alertmanager config under `apps/docker/monitoring/` |
| `configs.cm.oidc.config` | Log in with Pocket ID (chapter 15) |
| `repoServer.initContainers: install-ksops` (`viaductoss/ksops:v4.5.1`, `ksops install --with-kustomize /custom-tools`) | Copies `ksops` + a matching `kustomize` into a shared volume. That image has no shell, so the binary is called directly |
| `repoServer.volumeMounts` | Those two binaries over `/usr/local/bin`, and the `sops-age` Secret at `/.config/sops/age` |
| `repoServer.env` `SOPS_AGE_KEY_FILE`, `XDG_CONFIG_HOME` | Where sops finds the cluster key |
| `application.resourceTrackingMethod: annotation` | Track ownership by annotation, not the `app.kubernetes.io/instance` label Helm charts already use in selectors |
| `resource.customizations` (IngressRoute always Healthy) | Argo CD has no health check for Traefik's CRD |
| `resource.exclusions` (Events) | Don't track Events |
| `rbac.policy.default: role:readonly`, `g, admin, role:admin` | Logged-in users read-only unless in the Pocket ID group `admin` |

**4. Log in:** https://argo.hughboi.cc, user `admin`, password from `kubectl -n argocd get secret argocd-initial-admin-secret -o jsonpath='{.data.password}' | base64 -d`. Change it (User Info → Update Password), then delete that secret.

**5. Hand over to git:**

```bash
kubectl apply -f apps/kubernetes/talos/argocd/root.yaml
kubectl -n argocd get applications -w        # each one: Synced + Healthy, wave by wave
```

When adopting a cluster that was set up by hand (as this one was), Argo CD takes over the existing objects (same names) and shows any differences as *OutOfSync*. Review each diff in the UI before syncing. The old Helm release records (`sh.helm.release.v1.*` Secrets) aren't used any more; **don't** `helm uninstall` anything (that deletes the resources). Delete the release Secrets instead once everything is Synced.

## 9.4 Working with it

| Task | How |
|---|---|
| Change anything | Branch → edit → PR → merge. Argo CD notices within seconds (Gitea webhook, below); its ~3 minute poll is the fallback (or press *Refresh*) |
| See what will change | Argo CD UI → app → *Diff*; or `kustomize build …` / `helm template …` locally |
| Roll back | `git revert` the merge, push. Argo CD applies the previous state |
| Cilium changes | Merge, then **Sync** `cilium` by hand after reading the diff |
| Hold an app still (maintenance) | App → *Details* → disable auto-sync; re-enable afterwards |
| Gitea is down | Nothing breaks: running apps keep running, Argo CD just can't fetch changes |
| Argo CD is broken (break-glass) | Apply from your checkout: `helm upgrade --install …` per chapter / `kustomize build --enable-alpha-plugins --enable-exec --load-restrictor LoadRestrictionsNone <folder> \| kubectl apply -f -` (`deploy.sh --direct` does all of it) |

**Add an app:** create `apps/kubernetes/talos/apps/<name>/` with a `kustomization.yaml` (chapter 11), merge. The ApplicationSet creates an Application called `<name>` deploying to namespace `<name>`. Nothing to register.

**Add a platform component:** values in `platform/<name>/values.yaml`, an Application in `argocd/apps/<name>.yaml` (copy `headlamp.yaml`, set chart, version, wave), its chart repo in the `talos` project's `sourceRepos` and its namespace in the `talos-apps` project's `!namespace` list (both in `project.yaml`), and a `helm upgrade --install` line in `deploy.sh --direct` so break-glass stays complete. The **version lives only in the Application**: `deploy.sh` reads it from there (`chart_version <name>`), so Renovate bumps one place.

**Retiring an app** doesn't delete anything by itself: the ApplicationSet has `preserveResourcesOnDeletion: true`, so when a folder leaves `apps/` Argo CD removes the Application but keeps its namespace, data and volumes. A mistaken rename can't wipe every app. Delete the namespace by hand once you're sure (chapter 11.6).

## 9.5 Keeping versions current: Renovate (live)

Renovate is a bot that opens PRs when a new version exists. **Live since 2026-10-22**, running as a Gitea Actions workflow (`.gitea/workflows/renovate.yaml`), not in the cluster: how it runs, what merges itself and what waits for you is in [docs/Renovate.md](../Renovate.md). `renovate.json` (validated with `npx --package renovate renovate-config-validator renovate.json`) covers, for this route: Helm charts in `argocd/apps/*.yaml` (`argocd` manager; always reviewed, never automerged), image tags in `apps/*` and `platform/*` (patch updates may automerge, databases never), and the Talos and Cilium versions in `talos/lab/` (one PR each, never automerged: merging is only half of those upgrades, chapter 12). It runs as the Gitea user `renovate-bot` (collaborator with write); its token is the repo Actions secret `RENOVATE_TOKEN` ([Renovate.md](../Renovate.md)).

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| App *Unknown*, "repository not accessible" | Repo Secret missing/wrong, or token expired | `kubectl -n argocd get secret homelab-repo`; recreate (9.3 step 1) |
| `ksops: … not found` / plugin error | repo-server lacks KSOPS | Values above; `kubectl -n argocd logs deploy/argocd-repo-server -c install-ksops` |
| App stays **OutOfSync** right after a *successful* sync | The API server filled in a default the manifest leaves out (e.g. `action: replace` on Prometheus relabelings), so git and the cluster never match | Find the field: compare `spec` of the git object and `kubectl get -o yaml`; write the default into git (done for `uptime` and the pve-exporter ServiceMonitor, 2026-10-21) |
| `cilium` OutOfSync | Expected: Cilium was installed at bootstrap and its app is manual-sync | Review the diff in the UI, then sync by hand (a bad CNI change cuts off everything) |
| `Failed to get the data key` while rendering | File not encrypted to the cluster key | Path matches the `.sops.yaml` rule? `sops updatekeys` |
| An app OutOfSync forever on one field | Something else mutates it (webhook `caBundle`, defaults) | `ignoreDifferences` on that field (see `kube-prometheus-stack.yaml`) |
| Hubble certs change on every render | Template-time cert generation | `hubble.tls.auto.method: cronJob` |
| A parked app keeps coming back | Scaled down by hand, git says 1 replica | Park in git (`replicas: 0` in its kustomization, chapter 11) |

Next: [10 · Observability](10-Observability.md)


## Gitea webhook (instant sync)

Since 2026-10-25 Gitea tells Argo CD about every push to `main` (type **Gogs**, URL `https://argo.hughboi.cc/api/webhook`, push events, branch `main`; defined in `.gitea/webhooks.tsv` and applied with `scripts/gitea-webhooks.sh --apply`), so a merge shows up in Argo CD within seconds instead of after the ~3 minute poll. The webhook is unsigned; the `/api/webhook` route only accepts Athena's address (10.10.10.8, Traefik middleware `webhook-from-gitea` in `platform/routes/ui-routes.yaml`), and it can only trigger a refresh. This relies on Traefik seeing real client IPs (`externalTrafficPolicy: Local`, one Traefik per worker).
