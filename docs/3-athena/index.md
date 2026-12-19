---
tags: [area/athena, type/readme]
reviewed: 2026-12-18
---

# 3. Athena

Athena (VM 108 on pve-srv-1, `10.10.10.8`) is the management plane and the bastion: git, the automation that changes the lab, internal DNS, and the keys that go with them. It is what must work to fix or rebuild anything else, so it runs only that. Apps run on Talos; the front door (Traefik) is the edge VM; sign-in and the vault move to the auth VM ([Roadmap](../Roadmap.md), Phase 4).

> ▸ **Build order:** [BUILD.md](../BUILD.md), Phase 5: after storage; before OpenTofu's other folders (Athena holds their state), Docker and Talos.

## What runs here

Each is a Docker Compose stack under `apps/docker/<name>/`; `apps/docker/deploy-targets.txt` says how a merge deploys it.

| Service | What | How you reach it |
|---|---|---|
| [Gitea](../../apps/docker/gitea/README.md) | The repo, CI (the runner is its own VM), the container registry. GitHub holds a private mirror and a public filtered copy ([8-gitops](../8-gitops/index.md#github-mirror)) | https://gitea.hughboi.cc through the edge; Argo CD uses `http://10.10.10.8:3000` |
| [Semaphore](../../apps/docker/semaphore/README.md) | Runs every playbook: deploys on merge, scheduled jobs, by hand. Holds the SSH key to every host and the homelab age key | https://semaphore.hughboi.cc through the edge, Pocket ID sign-in |
| [BIND](../../apps/docker/bind9/README.md) | Internal DNS: authoritative for `hughboi.cc`, recursive through its Unbound sidecar, query log to Loki. A secondary on the Le Potato (`ns2`, `10.10.10.9`, `apps/docker/bind9-secondary`) is built but not live yet (2026-12-18) | `10.10.10.8:53` (host network, so the address never changes) |
| [tofu-state](../../apps/docker/tofu-state/README.md) | Postgres with OpenTofu's encrypted state | loopback only; `scripts/tofu.sh` tunnels to it |
| [docs](../../apps/docker/docs/README.md) | This documentation as a site | https://docs.hughboi.cc |
| Alloy (`apps/docker/alloy-athena`) | Ships Athena's logs and metrics to the monitor VM, with its lab CA certificate | — |

Also on the host, installed by playbooks rather than Compose: the timers of the scheduled jobs and merge-watch (`ansible/playbooks/ubuntu/scheduled-jobs`, `ubuntu/merge-watch`), the hourly drift check (`ubuntu/config-drift`), the repo checkout they run from, and the cluster tools and credentials that make Athena the bastion for Talos (`ubuntu/cluster-access`).

## Build it

Athena's VM is in OpenTofu (`opentofu/bootstrap`, the one folder whose state stays in git, since Athena holds the others'). Normally it comes back from PBS; from nothing:

1. The VM: `scripts/tofu.sh bootstrap apply` from the Mac ([opentofu/bootstrap](../../opentofu/bootstrap/README.md)).
2. The host, from the Mac (before Semaphore exists), in `ansible/`:

   ```sh
   ansible-playbook playbooks/ubuntu/setup-athena/main.yaml -l athena
   ```

   It installs Docker, OpenTofu and the static `age` and `sops` binaries, clones the repo, pins Athena's resolver to BIND (below), and starts BIND, Gitea and Semaphore.
3. The homelab age key back in place, in both locations, from Vaultwarden ([sops-secrets.md](../8-gitops/sops-secrets.md#the-keys)).
4. The other stacks (tofu-state, docs, Alloy) and Semaphore's first run (`apps/docker/semaphore/MANUAL.md`), then the Semaphore templates from git: `scripts/semaphore-templates.sh --apply`.
5. From then on, playbooks run through Semaphore; the host timers come from their playbooks.

## Things that bite

- **Athena resolves through BIND only.** systemd-resolved doesn't keep DHCP's server order and once picked Quad9, which can't answer internal names (git and curl then fail with "does not have any RR of the requested type" while `dig @10.10.10.8` works). Netplan's `nameservers:` doesn't survive either: cloud-init rewrites `/etc/netplan/50-cloud-init.yaml` at every boot. `setup-athena` writes a systemd-resolved drop-in (`/etc/systemd/resolved.conf.d/dns.conf`, `DNS=10.10.10.8`) instead. Check: `resolvectl status eth0` shows `Current DNS Server: 10.10.10.8`.
- **The age key, not apt's.** `apt install age` is dynamically linked and silently fails inside Alpine containers (Semaphore's); `setup-athena` installs the static release binaries. Check: `file /usr/local/bin/age` says "statically linked".
- **Two copies of the homelab key** (`~/.config/sops/age/keys.txt` and `/etc/sops/age/keys.txt` for Semaphore): replacing the key means both ([sops-secrets.md](../8-gitops/sops-secrets.md#the-keys)).
- **Semaphore can't deploy itself**: a merge to `apps/docker/semaphore/` is deployed by hand on Athena (`deploy-targets.txt` says how).
- **Ports are published on Athena's own addresses, not `0.0.0.0`**, and the published-ports firewall lets only the edge VM reach the web ports ([Docker](../6-docker/index.md)).

## Pages

| Page | What |
|---|---|
| [Ansible.md](Ansible.md) | How playbooks run: where they start from, what they manage, where each spec lives |
| [`ansible/playbooks/README.md`](../../ansible/playbooks/README.md) | Every playbook, its hosts, kind and when it was last tested |
| [Schedules.md](../Schedules.md) | Everything that runs on a timer |
