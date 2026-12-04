Documentation: https://docs.gitea.com/

## Routing (Athena, not dock-prod)

Gitea runs on Athena, but Traefik runs on dock-prod — Traefik's Docker-label discovery only
sees containers on its own host, so `compose.yaml` publishes port 3000 directly and the
`gitea.hughboi.cc` route lives as a static entry in
[`apps/docker/traefik/data/config.yaml`](../traefik/data/config.yaml) on dock-prod instead of
labels here. See [6-docker/index.md](../../../docs/6-docker/index.md) for the full explanation.
If `gitea.hughboi.cc` ever 404s/times out after this container is confirmed healthy, that
static route (or Traefik's reachability to `10.10.10.8:3000` across the VLAN firewall) is
the first place to check — not this compose file.

## SSH Keys
1. On gitea... -> Profile -> SSH -? Add Key -> upload public key
2. On client, e.g. MacOS, test ssh using port 222. 
```
ssh -T -p 222 git@gitea.hughboi.cc
```
3. If that works, we need to edit the ssh config file so we don't need to keep specifying port
Ctrl + Shift + P -> Remote-SSH: Open SSH Configuration File and add the following: <br>
```
Host gitea.hughboi.cc
  HostName gitea.hughboi.cc
  User git
  Port 222
  IdentityFile ~/.ssh/id_ed25519 # optional
  IdentitiesOnly yes # optional
```
- This also adds this to the ~/.ssh/config file on your client (dock-prod e.g.)


## OIDC

Sign-in is Pocket ID (`docs/5-security/Controls.md`). The setup is in Gitea's own settings (Site Administration → Authentication Sources), not in this folder.



## Runner
1. Grab registration token from **Settings** -> **Actions** -> **Runners** -> **Create New Runner** and put it in `.env.sops` as `REGISTRATION_TOKEN` (`scripts/sops-set.sh gitea REGISTRATION_TOKEN` on Athena)
2. If I need to recreate config file back to defaults run this:
```sh
sudo docker run --entrypoint="" --rm docker.io/gitea/act_runner:0.4.0 act_runner generate-config > config.yaml
```
3. Stand up container and you will see it in active runners once connected. This stack is never deployed on merge (the runner is part of it, so CI would stop itself mid-deploy): run the `sops-deploy` template with Limit `athena` from Semaphore (`apps/docker/deploy-targets.txt`)

**How CI jobs run** (`config.yaml`): each job is a throwaway container from
`docker.gitea.com/runner-images:ubuntu-*`, as root, on the `gitea_gitea` network (so it reaches
`http://gitea:3000`). Things that bit us once the runner finally worked (2026-10-20):

- **Network name:** must be the real Docker name `gitea_gitea` (Compose prefixes the project), or
  every job fails with "network gitea not found".
- **DNS:** jobs inherit Athena's resolvers unless told otherwise; Athena's DHCP list includes
  AdGuard → Unbound, which intermittently SERVFAILs CDN hosts (GitHub release assets, Galaxy's
  S3), so tool downloads failed at random. `options: "--dns 10.10.10.8 --dns 9.9.9.9"` pins jobs
  to BIND9 + Quad9.
- **Python is "externally managed"** (PEP 668): use `pip install --break-system-packages <tool>==<version>`
  in workflows (the container is discarded after the job). Pin versions so CI doesn't change under you.
- **Pin downloaded binaries by checksum**, not just version (the Trivy step shows how): release
  assets do disappear (Trivy 0.58.1's did) and can be replaced.
- After changing `config.yaml`: on Athena `git pull`, then `docker restart gitea-runner` (the file is
  bind-mounted; a restart re-reads it).
- Test a job's steps without pushing: `docker run --rm --network gitea_gitea --dns 10.10.10.8
  -v ~/homelab:/repo:ro docker.gitea.com/runner-images:ubuntu-latest bash -c '<the step>'`.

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
