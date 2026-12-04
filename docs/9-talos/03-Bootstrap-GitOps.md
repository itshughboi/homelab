# 3. Bootstrap GitOps

Goal: from the running but NotReady cluster that [chapter 2](02-Build-From-Code.md) leaves you, to Cilium on every node and Argo CD running everything else from git. Two scripts do it: `talos/lab/scripts/bootstrap.sh` (Cilium) and `apps/kubernetes/talos/deploy.sh` (Argo CD). Each prints what it does and stops on the first error.

All commands run from the repo root on `main`.

## 3.1 Cilium

Cilium is installed with Helm by `bootstrap.sh`, then adopted by Argo CD in 3.3. Run it from `talos/lab`:

```bash
cd talos/lab
```

```bash
scripts/bootstrap.sh
```

What it does, in order (it is safe to re-run):

1. Waits until cp1 (the first control plane in `nodes.txt`) answers on its installed IP.
2. Runs `talosctl bootstrap` on cp1. After Terraform this prints `already bootstrapped`: Terraform did it.
3. Writes `rendered/kubeconfig` with `talosctl kubeconfig` and waits until the API answers on the VIP.
4. Installs Cilium `CILIUM_VERSION` from `env.sh` (`helm upgrade --install cilium cilium/cilium -n kube-system -f cilium/values.yaml`), waiting up to 10 minutes.
5. Applies `cilium/lb-pool.yaml` (LoadBalancer pool 10.10.30.70-79 and the L2 announcement policy).
6. Runs `talosctl health` and lists the nodes.
7. Creates `rendered/talosconfig-reader` (role `os:reader`, one year) if it doesn't exist ([2.5](02-Build-From-Code.md#25-the-read-only-talosconfig)).

The script sources `env.sh` in its own process only. Go back to the repo root and load it in your shell, otherwise `kubectl` falls back to `~/.kube/config`, which is another cluster:

```bash
cd ../..
```

```bash
source talos/lab/env.sh
```

The Cilium version lives in two places: `CILIUM_VERSION` in `talos/lab/env.sh` (used by `bootstrap.sh`) and `targetRevision` in `apps/kubernetes/talos/argocd/apps/cilium.yaml` (used by Argo CD). Both are 1.20.3 today; keep them equal. What each Cilium value does is in [chapter 5](05-Networking-Cilium.md).

*Verify:*

```bash
kubectl get nodes
```

Six nodes Ready within a minute or two. The other checks from [2.6](02-Build-From-Code.md#26-verify) now work too.

## 3.2 The bootstrap secrets

Argo CD needs two secrets before it can read or decrypt anything from git. Both are in `apps/kubernetes/talos/bootstrap/`, encrypted to the homelab and Mac keys only (the cluster can't decrypt its own key, [chapter 8](08-Secrets-SOPS.md)):

| File | Becomes | Why |
|---|---|---|
| `sops-age.sops.yaml` | Secret `argocd/sops-age`: the cluster's age private key | KSOPS in the Argo CD repo-server decrypts every other `*.sops.yaml` with it |
| `homelab-repo.sops.yaml` | The Argo CD repository credential for `http://10.10.10.8:3000/hughboi/homelab.git` (a read-only Gitea token) | Argo CD clones the repo with it |

`deploy.sh` decrypts and applies both. If `homelab-repo.sops.yaml` were missing, it stops and tells you to create it with `apps/kubernetes/talos/secret.sh argocd-repo` ([9.3](09-GitOps-ArgoCD.md#93-bootstrap-by-hand)).

## 3.3 Argo CD and the app of apps

> [!IMPORTANT]
> **Data to keep?** Restore the Longhorn volumes before this step, or every app gets a new, empty volume. The order is in [13.2](13-Rebuild-DR.md#the-whole-cluster-is-gone-the-host-is-fine) ("Why Longhorn before Argo CD"). While the Longhorn backups to TrueNAS are paused (since 2026-11-30), the newest data is only inside the PBS backups of the worker VMs.

With `env.sh` loaded in your shell:

```bash
apps/kubernetes/talos/deploy.sh
```

What it does:

1. Checks that the Talos cluster answers and that `helm`, `kustomize`, `ksops` and `sops` are on `PATH`.
2. Creates the `argocd` namespace and applies the two bootstrap secrets (3.2).
3. Installs Argo CD with Helm, at the chart version in `apps/kubernetes/talos/argocd/apps/argocd.yaml` (10.10.5 today), with `apps/kubernetes/talos/platform/argocd/values.yaml` (KSOPS, Pocket ID login).
4. Applies `apps/kubernetes/talos/argocd/root.yaml`: the Application `talos-root`, the only one applied by hand. It syncs `apps/kubernetes/talos/argocd/apps/` from `main` (repo by IP, so no dependency on Traefik or DNS), with prune and self-heal. Every other Application, Cilium included, is defined there.
5. Prints the command for the initial admin password.

Argo CD then takes over. Watch it:

```bash
kubectl -n argocd get applications -w
```

Or in the UI at https://argocd.talos.hughboi.cc once Traefik, cert-manager and ExternalDNS are up.

Break-glass, when Argo CD itself is broken: `apps/kubernetes/talos/deploy.sh --direct` applies the platform and the apps straight from your checkout with the same chart versions ([9.4](09-GitOps-ArgoCD.md#94-working-with-it)).

## 3.4 Sync waves

Argo CD applies the Applications wave by wave; a wave starts when the one before is healthy:

| Wave | Applications |
|---|---|
| -10 | `project` (the AppProject `talos`) |
| -5 | `cilium` (manual sync) |
| -4 | `cilium-config`, `longhorn`, `cert-manager` |
| -3 | `kube-prometheus-stack` |
| -2 | `traefik`, `external-dns`, `argocd`, `loki`, `blackbox` |
| 0 | `platform-config` |
| 1 | `alloy` |
| 5 | `descheduler`, `headlamp`, `oauth2-proxy` |
| 10 | `talos-apps` (ApplicationSet: one Application per folder in `apps/kubernetes/talos/apps/`) |

Why each wave sits where it does, and the settings every Application shares: [9.2](09-GitOps-ArgoCD.md#92-the-layout).

**`cilium` shows OutOfSync** after a fresh build: `bootstrap.sh` installed it with Helm, so its resources lack Argo CD's tracking annotation. It is on manual sync on purpose (a bad CNI change cuts off everything, Argo CD included). Open *App Diff* in the UI, check that only tracking metadata differs, then sync it by hand.

## 3.5 What done looks like

Fresh nodes pull every image first: right after `deploy.sh` many checks fail (pods `ContainerCreating`, apps answering 503). Wait about 10 minutes.

```bash
kubectl -n argocd get applications
```

Every Application Synced and Healthy (`cilium` OutOfSync until you sync it by hand, 3.4).

```bash
talos/lab/scripts/verify.sh
```

It checks nodes, Cilium, etcd, `talosctl health`, Argo CD, every pod, each app's URL, the SSO hand-off to Pocket ID, the firewall paths in and out of the cluster, the central uptime checks and the Argo CD webhook. It prints `ALL CHECKS PASSED`; its exit code is the number of failed checks. It needs the SSH key `~/.ssh/homelab-mac_id_ed25519` for the checks it runs from the Proxmox hosts, Athena and dock-prod.

> [!NOTE]
> As of 2026-12-01 the script's app list still includes `semaphore` and `file`. No route in `apps/kubernetes/talos/` serves `semaphore.talos.hughboi.cc` (Semaphore in this cluster was retired 2026-11-14) or `file.talos.hughboi.cc`, so expect those two checks to fail until the list is fixed.

Then:

- Log in to Argo CD with SSO and delete `argocd-initial-admin-secret` once that works.
- If you haven't yet, save the encrypted Terraform state ([2.3](02-Build-From-Code.md#23-build), step 5).

Next: [4 · Changing the cluster](04-Changing-The-Cluster.md)
