---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

Documentation: https://docs.gitea.com/

## Routing

https://gitea.hughboi.cc goes through the edge VM's Traefik (`apps/docker/edge/dynamic/routes.yaml`, service `gitea` → `http://10.10.10.8:3000`); Gitea publishes 3000 on Athena's address for it. Argo CD and the runner reach Gitea directly at `http://10.10.10.8:3000`. If the name fails while the container is healthy, look at that route and at the published-ports firewall on Athena first.

## SSH Keys
1. On gitea... -> Profile -> SSH -? Add Key -> upload public key
2. On client, e.g. MacOS, test ssh using port 222. 
```
ssh -T -p 222 git@gitea.hughboi.cc
```
3. If that works, we need to edit the ssh config file so we don't need to keep specifying port Ctrl + Shift + P -> Remote-SSH: Open SSH Configuration File and add the following: <br>
```
Host gitea.hughboi.cc
  HostName gitea.hughboi.cc
  User git
  Port 222
  IdentityFile ~/.ssh/id_ed25519 # optional
  IdentitiesOnly yes # optional
```
- This also adds this to the ~/.ssh/config file on your client (dock-prod e.g.)


## Who can sign up and see what

Set in `compose.yaml` as `GITEA__...` variables (the image writes them into `app.ini` at every start, so git wins over the file): no sign-up (local or OpenID), new repos private. Nothing can be read without a login (`REQUIRE_SIGNIN_VIEW`), and the repos are private (security scan 2026-12-18, #798). Who reads with what:

| Reader | Login |
|---|---|
| The Docker hosts' checkouts, merge-watch's clone, the image builds on Athena | a read-only SSH deploy key per host (`ansible/playbooks/docker/repo-checkout`) |
| merge-watch, CI results | a token that can only read (`scripts/gitea-read-token.sh`) |
| The CI runner and setbook, image pulls | a token each that can only pull images (`scripts/gitea-registry-logins.sh`) |
| Argo CD | its token (`apps/kubernetes/talos/bootstrap/homelab-repo.sops.yaml`) |
| CI jobs, Renovate | the job's own token; `RENOVATE_TOKEN` |

## OIDC

Sign-in is Pocket ID (`docs/5-security/Controls.md`). The setup is in Gitea's own settings (Site Administration → Authentication Sources), not in this folder.



## Runner

CI runs on its own VM since 2026-12-03: [`../gitea-runner/README.md`](../gitea-runner/README.md) (runner `hermes` on `runner`, 10.10.10.11). It was part of this stack until then, which is why this stack could not deploy on merge; now it does (`apps/docker/deploy-targets.txt`).

## Actions
1. Clone desired repo to my machine
2. Add a '.gitea' folder
3. add a 'workflows' folder under '.gitea.'
4. Give file a name like 'test.yaml'
5. Commit/push back to repo and it should start going
```
mkdir -p .gitea/workflows
```
```
code .gitea/workflows/test.yaml
```
```
git add .gitea/workflows/test.yaml
git commit -m "Add test Gitea Actions workflow"
git push origin main
```


## Backups

The nightly `athena-dumps` job (`ansible/playbooks/backup/host-backups/`) takes a `pg_dump` of `gitea-postgres` and a tar of `/home/hughboi/data/gitea`. Athena itself is a VM backed up to PBS.
