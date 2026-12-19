---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

Stop or tear down a Docker Compose service on a remote host from Semaphore — no manual SSH required.

## Why this exists

Stopping a Docker service otherwise means an SSH session (Portainer did it for dock-prod until it was retired on 2026-12-02). This playbook is the no-SSH stop button for every Docker host, most useful for testing a redeploy: stop the service here, then bring it back with `sops-deploy`.

## What it does NOT do

It doesn't start services back **up**. Bringing a service up needs its decrypted `.env` (SOPS), which is `sops-deploy`'s job — use that. This playbook deliberately does no SOPS decryption, because stopping/removing existing containers doesn't need the secrets.

## ⚠️ The Gitea bootstrap exception — do NOT stop Gitea and expect Semaphore to restart it

Both this playbook and `sops-deploy` are driven by Semaphore, and **Semaphore's first step on every run is to clone the repo from Gitea over SSH (`ssh://git@10.10.10.8:222`)**. Gitea *is* that git-over-SSH endpoint.

So if you stop Gitea, Semaphore can no longer clone anything — every task fails at the checkout step with `Connection refused` on port 222, including the `sops-deploy` task that would bring Gitea back up. It's a chicken-and-egg: you can't use the tool that depends on Gitea to start Gitea.

**Gitea is the one Athena service that must be (re)started manually**, directly on Athena, not through Semaphore:

```sh
cd ~/homelab
./scripts/sops-run.sh gitea up -d
```

(This works because the repo is already cloned locally on Athena — no Gitea fetch needed. It decrypts `.env.sops` in memory, no plaintext hits disk.)

Every *other* Athena service (bind9, etc.) is fine to stop/start via Semaphore — Gitea is special only because it's Semaphore's own git source.

## Actions

| action | effect | bring back with |
|---|---|---|
| `stop` | stop containers, keep them | `sops-deploy` |
| `down` | stop **and remove** containers + network; **named volumes/data untouched** | `sops-deploy` |

## Usage

Always `-l`-limit the run to the single host that runs the service — the playbook aborts if a run targets more than one host.

```sh
# run from the repo root. stop Gitea on Athena (to test a Semaphore redeploy):
ansible-playbook -i ansible/inventories/hosts.ini ansible/playbooks/docker/compose-control/main.yaml -e service=gitea -e action=stop -l athena

# fully tear down before a clean redeploy:
ansible-playbook -i ansible/inventories/hosts.ini ansible/playbooks/docker/compose-control/main.yaml -e service=gitea -e action=down -l athena
```

**As a Semaphore Task Template:** it is `athena-stop-container` in `ansible/semaphore/templates.json`: the shared inventory, `service` and `action` as Survey Variables (prompted each run), limited to `athena` (the management-plane services this is mostly for). From the repo root: `scripts/semaphore-run.sh athena-stop-container service=bind9 action=stop`. There is no template for dock-prod; use the command above with `-l dock-prod`.

## Adding a target host

Add it under `[docker]` in `ansible/inventories/hosts.ini` (there are no per-playbook inventory files anymore). Every run must still be `-l`-limited to a single host.
