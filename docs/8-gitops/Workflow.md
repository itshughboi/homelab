# GitOps Change Workflow

How to make a change to this repo **safely** — from "I want to edit something" to "it's running on
the cluster." Pairs with [index.md](index.md) (the overview) and the Talos Argo CD runbook
[9-talos/09](../9-talos/09-GitOps-ArgoCD.md).

> [!NOTE] Read this first if you're about to "just commit to main"
> On a GitOps repo, `main` is not "latest code" — it's **the live cluster state**. The habit below
> is what stops a typo from becoming a deploy.

---

## The mental model

```
feature branch ──(PR + CI + review)──▶ main ──(ArgoCD auto-syncs)──▶ cluster
   "draft"              "promote"         "live"        "deployed"
ArgoCD ignores it                    ArgoCD watches this (targetRevision: main)
```

- **branch = draft.** ArgoCD only watches `main`, so commits on a branch deploy **nothing**. A
  branch is a safe place to experiment.
- **main = live.** `apps/kubernetes/talos/argocd/root.yaml` and the ApplicationSet in `argocd/apps/apps.yaml` use `targetRevision: main` with auto-sync
  (`prune` + `selfHeal`). A change landing on `main` **is** a deploy.
- **merge = the deploy button.** That's why you review the PR — you're approving *"this goes live,"*
  not just *"this code."*

---

## The flow (with commands)

Example: pin the Talos AdGuard's image.

```sh
# 1. Branch off main (ArgoCD ignores this branch)
git switch -c fix/pin-adguard

# 2. Make the change + commit
#    edit apps/kubernetes/talos/apps/adguard/adguard-deployment.yaml
git add -A && git commit -m "fix(adguard): pin image to v0.107.x"

# 3. Push the branch — CI runs automatically (see "Validation" below)
git push -u origin fix/pin-adguard

# 4. Open a PR (branch -> main), review the diff, wait for CI green
#    in the Gitea UI (Gitea is primary; GitHub is only a mirror)

# 5. Merge the PR -> the commit is now on main
#    -> ArgoCD (polling ~3 min, or via webhook) applies it to the cluster
```

---

## Docker services: merge is the deploy button too

The Docker route (dock-prod, Athena) works the same way since 2026-10-21: merging a change under
`apps/docker/<service>/` starts the Semaphore deploy for that service and fails the workflow if the
containers don't come up healthy. Rollback is the same `git revert`. See
[6-docker/Deploy-On-Merge](../6-docker/Deploy-On-Merge.md).

---

## Two kinds of "testing" — know which you need

| | Catches | Where it happens | Needs a running cluster? |
| --- | --- | --- | --- |
| **Validation** | Bad YAML, typos, wrong fields, invalid k8s schema, broken compose files | **CI on the branch/PR** (`kustomize build` + `kubeconform`, yamllint, `docker compose config` on every Docker service, ansible-lint, gitleaks, Trivy) | **No** |
| **Runtime** | "Does the app actually start and behave right?" | A running cluster (real or throwaway) | **Yes** |

The "a syntax error that ArgoCD tries to deploy" worry is **Validation** — caught by CI *before*
merge, with no cluster involved. That's the whole reason to branch: it gets your change in front of
CI before it can reach `main`.

> [!IMPORTANT] Checks run on the PR, before `main`
> `.gitea/workflows/ci.yaml` runs on **PRs to `main`** and again on **pushes to `main`** (the
> merge). `main` is protected, so changes land through a PR; that's what puts them in front of CI
> before they can deploy.

### What CI checks, and how much

Each job only checks the part of the repo the change touches (job *Detect changed areas* works it
out), so a one-playbook PR doesn't wait for 60 playbooks:

| Change | What runs |
|---|---|
| One playbook (`ansible/playbooks/<area>/<name>/`) | Syntax check + ansible-lint of **that playbook** |
| `ansible/inventories/`, `group_vars`, `ansible.cfg`, `requirements.yaml`, `ansible/files/` | Every playbook (shared by all of them) |
| One Talos app (`apps/kubernetes/talos/apps/<app>/`) | kustomize build + kubeconform of **that app** |
| `platform/`, or the dashboards / Alertmanager config in `apps/docker/monitoring/` | The platform build (it reads those files) |
| `apps/kubernetes/talos/components/` | Every app (they all include it) |
| Only `*.md` or `_sunset/` | The job is skipped |
| `.gitea/workflows/ci.yaml` itself | Everything |

Every **Sunday 03:23** a scheduled run checks the whole repo, which catches what the scoping can't
(a new lint rule, a shared file that broke a playbook nobody touched). It never deploys.

**All checks passed** (`ci-ok`) is the one status `main` requires: it's red if any job failed, and skipped jobs count as fine. After a merge, merge-watch on Athena waits for it to be green and then deploys (`ansible/playbooks/ubuntu/merge-watch`).

---

## Three safety layers

```
1. CI on the branch   -> blocks invalid manifests before merge          (most bugs)
2. ArgoCD health      -> shows the moment a pod won't start after deploy
3. git revert         -> one command, ArgoCD rolls the cluster back      (escape hatch)
```

**Rollback.** CI guarantees a manifest is *valid*; it can't know your new memory limit is too low
and the app will OOM. For "valid but wrong," revert the commit:

```sh
git revert <bad-commit-sha>     # creates an inverse commit
git push                        # via a branch+PR (main is protected: no direct pushes)
# ArgoCD sees main changed -> restores the previous working state
```

---

## Risky changes → test on a throwaway cluster first

For a change scary enough that you want to *watch it run* before it touches the real cluster (a big
Longhorn bump, restructuring an app's storage), spin up a local cluster, apply just that change,
observe, throw it away:

```sh
k3d cluster create scratch      # free, runs on your laptop, ~30s
# kubectl apply / argocd app sync your branch against it, watch it, then:
k3d cluster delete scratch
```

Same muscle as the bare-metal rebuild drill — you won't need it most weeks.

---

## Right now: everything is live

Argo CD runs the Talos cluster (since 2026-10-21) and deploy-on-merge runs the Docker hosts, so a
merge to `main` **is** a deploy on both. (k3s was never built: [retired](../_sunset/7-k3s/index.md).)

`main` is **protected** in Gitea (since 2026-10-21): no direct pushes, no force-pushes, it can't be
deleted. Every change goes branch → PR → merge, and CI must pass first: `main` has one required status, **All checks passed** (the `ci-ok` job in `.gitea/workflows/ci.yaml`; Gitea → repo Settings → Branches → `main` → status checks).

## Branches: how long do they live?

**Short.** A branch is one change on its way to `main`:

1. Branch off `main`, make one focused change (a fix, a feature, a doc update).
2. Push it and open a PR. CI checks it.
3. Review the PR. Small changes can merge as soon as CI is green.
4. Merge: the change goes live (deploy-on-merge / Argo CD).
5. **Delete the branch.** Its commits are in `main` now; the branch is just a leftover name.
   Gitea deletes it automatically when you merge (repo setting "Delete branch after merge",
   on since 2026-10-21).

There's no long testing period *on the branch*. The testing happens before the PR (dry runs,
`--check --diff`, a throwaway preview), in CI, and right after the merge (health gates, uptime
checks). If something's wrong after merging, revert the PR (Gitea's "Revert" button makes a new PR
that undoes it), and merging the revert deploys the previous version.

Keeping old branches around doesn't protect anything, and they pile up (52 had, all already merged,
on 2026-10-21). `git branch -r --merged origin/main` lists the ones that are safe to delete.

---

## Quick reference

```sh
git switch -c <type>/<short-desc>      # feat/  fix/  chore/  docs/
# …edit…
git add -A && git commit -m "type(scope): summary"
git push -u origin <branch>            # CI runs here
# open PR → review → CI green → merge to main → ArgoCD / deploy-on-merge deploys; branch auto-deleted
git revert <sha>                       # undo a bad change; ArgoCD rolls back
```
