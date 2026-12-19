---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 8. Secrets: SOPS + age + KSOPS

Goal: every secret the cluster needs lives **in git, encrypted**, so the whole cluster (secrets included) rebuilds from the repo plus one private key, and plaintext never touches git.

Rules this setup follows:

1. **One way in.** Secrets enter the cluster only from `*.sops.yaml` files in the repo. No hand-made `kubectl create secret` that git doesn't know about (it would vanish on rebuild).
2. **Least access.** Each file is encrypted only to the keys that need it.
3. **Plaintext never on disk.** Values go from a hidden prompt straight into `sops`.
4. **The repo is public-mirrored.** gitleaks runs in a pre-commit hook and in CI as a second net.

## 8.1 How SOPS + age work

- **age** is a modern file-encryption tool. A key pair is a *public* recipient (`age1…`, safe to share) and a *private* key (`AGE-SECRET-KEY-1…`, never shared).
- **SOPS** encrypts the **values** of a YAML file but leaves the keys readable, so diffs show *what* changed (`data.password`) without showing the secret. A random data key encrypts the values; that data key is then encrypted separately to **each** recipient, so any one private key can decrypt the file.
- **`.sops.yaml`** (repo root) maps file paths to recipients. First matching rule wins.

| Rule (path) | Recipients | Why |
|---|---|---|
| `apps/kubernetes/talos/bootstrap/*.sops.yaml` | homelab key `age1e77n…`, Mac key `age1zafq…` | Bootstrap secrets (the cluster's own private key, Argo CD's repo token) exist **before** the cluster can decrypt anything: people only |
| `apps/kubernetes/talos/**/*.sops.yaml` | homelab, Mac, **cluster** `age1udx8…` | Everything Argo CD applies: the cluster must decrypt it |
| `talos/**/*.sops.yaml` | homelab, Mac | Talos cluster secrets (CAs, etcd keys): people only |
| `apps/docker/**/*.sops` | homelab | Docker `.env` files, decrypted on Athena at deploy time |

These are the rules this cluster uses. All nine rules (OpenTofu, Ansible and the rest) are in [docs/8-gitops/sops-secrets.md](../8-gitops/sops-secrets.md).

| Key | Private half lives | Backed up |
|---|---|---|
| homelab `age1e77n…` | Athena `~/.config/sops/age/keys.txt` | Vaultwarden |
| Mac `age1zafq…` | `~/Library/Application Support/sops/age/keys.txt` | Vaultwarden |
| cluster `age1udx8…` | Secret `argocd/sops-age` (from `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml`) | In git, encrypted to the two people keys |

Make a new key pair: `age-keygen -o keys.txt` (prints the public key). Back up the private key before using it.

## 8.2 Create an encrypted Secret by hand

Example: the Cloudflare token for cert-manager.

```bash
read -rs "TOKEN?Cloudflare token: "; echo        # zsh; in bash: read -rsp 'Cloudflare token: ' TOKEN
kubectl create secret generic cloudflare-token-secret -n cert-manager \
    --from-literal=cloudflare-token="$TOKEN" --dry-run=client -o yaml \
  | sops -e --input-type yaml --output-type yaml \
      --filename-override apps/kubernetes/talos/platform/cloudflare-token-secret.sops.yaml /dev/stdin \
  > apps/kubernetes/talos/platform/cloudflare-token-secret.sops.yaml
unset TOKEN
```

- `--dry-run=client -o yaml` builds the Secret object **without** sending it to the cluster.
- `--filename-override` tells sops which `.sops.yaml` rule (recipients) to use, since it reads stdin.
- `read -s` keeps the value out of your shell history and off the screen.

Check it: `grep -c 'recipient: age1' <file>` shows 3 recipients; `sops -d <file>` shows the plaintext (only to you).

The shortcut `apps/kubernetes/talos/secret.sh put <dir> <namespace> <name> KEY…` does exactly this, prompting for each key; `secret.sh import <dir> <ns> <name>` encrypts an existing in-cluster Secret; `secret.sh edit <file>` opens one in your editor via sops.

## 8.3 Wire it into Kustomize (KSOPS)

Kustomize can't decrypt by itself. **KSOPS** is a Kustomize *generator plugin*: listed under `generators:`, it runs `sops -d` on the files you name and hands the decrypted Secrets to Kustomize. In the folder holding the secret (`platform/` here):

`ksops.yaml`:

```yaml
apiVersion: viaduct.ai/v1
kind: ksops
metadata:
  name: secrets
  annotations:
    config.kubernetes.io/function: |
      exec:
        path: ksops
files:
  - ./alertmanager-receivers.sops.yaml
  - ./argocd-oidc.sops.yaml
  - ./bind9-tsig.sops.yaml
  - ./cloudflare-token-secret.sops.yaml     # <- add the new file
  - ./grafana-admin.sops.yaml
  - ./grafana-oidc.sops.yaml
  - ./oauth2-proxy.sops.yaml
```

`kustomization.yaml` must list it once:

```yaml
generators:
  - ksops.yaml
```

Build locally (needs `ksops` on PATH and your age key):

```bash
kustomize build --enable-alpha-plugins --enable-exec --load-restrictor LoadRestrictionsNone apps/kubernetes/talos/platform | grep -A3 'kind: Secret'
# --load-restrictor: platform/ also reads the dashboards and Alertmanager config under apps/docker/monitoring/
```

Commit the `.sops.yaml` file and the `ksops.yaml` change. Argo CD's repo-server has `ksops` and the cluster key, so it decrypts while rendering and applies the plain Secret to the cluster (chapter 9).

## 8.4 Edit, rotate, revoke

| Task | How |
|---|---|
| Change a value | `sops <file>` (opens decrypted in `$EDITOR`, re-encrypts on save), commit. After the merge Argo CD applies the Secret and Reloader restarts the app's workloads (below) |
| Add a recipient (new laptop) | Add its public key to the rule in `.sops.yaml`, then `sops updatekeys -y <file>` for every matching file (from a machine that can already decrypt). Check with `grep recipient: <file>` |
| Remove a recipient | Remove it from `.sops.yaml`, `sops updatekeys -y`, **and rotate the secret values**: the old key can still decrypt old git history |
| Rotate the cluster key | New `age-keygen`, update `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml` and the cluster recipient in `.sops.yaml`, `updatekeys` all talos files, re-apply the bootstrap secret, restart `argocd-repo-server` |

### The pods pick up the change by themselves (Reloader)

A Secret's new value only reaches a container that starts after it changed: env vars are read at start, and most apps read mounted files once. So since 2026-12-17 Reloader (`apps/kubernetes/talos/argocd/apps/reloader.yaml`, values `apps/kubernetes/talos/platform/reloader/values.yaml`) restarts the Deployments and StatefulSets that use a changed Secret or ConfigMap, one rolling restart each.

- **Opt-in per app:** the component `apps/kubernetes/talos/components/reload-on-change` annotates the app's workloads with `reloader.stakater.com/auto: "true"`. Every app with a `ksops.yaml` uses it; a new app with secrets adds the line to its `components:`.
- **Why opt-in:** the platform's Helm charts (Traefik, Longhorn, cert-manager...) watch their own secrets or are restarted by their chart, and a restart of some of them (Longhorn's manager) is not free.
- **How it restarts:** it changes an annotation on the pod template (`reloadStrategy: annotations`). Argo CD only compares the fields git sets, so this doesn't show as drift and self-heal leaves it alone.
- **Check:** `kubectl -n reloader logs deploy/reloader-reloader | tail` names each workload it restarted and why. `ReloaderDown` alerts when it stops.

## 8.5 Secrets inventory

| Secret (namespace) | File | Keys |
|---|---|---|
| `sops-age` (argocd) | `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml` | `keys.txt`: the cluster's private age key |
| `homelab-repo` (argocd) | `apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml` | Gitea URL, user, read-only token |
| `bind9-tsig` (external-dns) | `platform/bind9-tsig.sops.yaml` | `secret` |
| `grafana-admin` (monitoring) | `platform/grafana-admin.sops.yaml` | `admin-user`, `admin-password` |
| `alertmanager-receivers` (monitoring) | `platform/alertmanager-receivers.sops.yaml` | `discord-webhook-url`, `healthchecks-url` (the dead man's switch ping URL) |
| `cloudflare-token-secret` (cert-manager) | `platform/cloudflare-token-secret.sops.yaml` | `cloudflare-token` |
| `argocd-oidc` (argocd) | `platform/argocd-oidc.sops.yaml` | `client-id`, `client-secret` (Pocket ID login, chapter 15) |
| `grafana-oidc` (monitoring) | `platform/grafana-oidc.sops.yaml` | `GF_AUTH_GENERIC_OAUTH_CLIENT_ID`, `GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET` |
| `oauth2-proxy` (oauth2-proxy) | `platform/oauth2-proxy.sops.yaml` | `client-id`, `client-secret`, `cookie-secret` |
| `<app>-env` (each app) | `apps/<app>/<app>-env.sops.yaml` | App passwords, DB credentials, API keys |
| Talos cluster secrets | `talos/lab/secrets.sops.yaml` | CAs, etcd/Talos keys, bootstrap token, secretbox key |

Never in git, even encrypted: the gitignored folders `rendered/` (talosconfig, kubeconfig, rendered configs) and `backups/` (etcd snapshots) under `talos/lab/`.

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| `sops: no matching creation rules` | sops matched the wrong path (stdin, or a temp file) | `--filename-override <real repo path>` |
| `Failed to get the data key` | Your key isn't a recipient of that file | `grep recipient:`; ask someone who can decrypt to `updatekeys` |
| Argo CD: `ksops … no such file` / plugin errors | repo-server lacks ksops or the key | Chapter 9 values: init container + `sops-age` mount |
| `sops updatekeys` left a file only one key can open | `.sops.yaml` edit wasn't saved first | Restore from git; always `grep recipient:` after |

Next: [9 · GitOps: Argo CD](09-GitOps-ArgoCD.md)
