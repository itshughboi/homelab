---
tags: [area/docker, type/readme]
---

# gitea-runner: the Gitea Actions runner VM

Runs every CI job for `hughboi/homelab`: the checks on each pull request, deploy-on-merge, the scheduled jobs. It lives on its own VM, `runner` (10.10.10.11, VM 111 on pve-srv-1, built by [`opentofu/vms`](../../../opentofu/vms/README.md)), so CI no longer shares Athena with Gitea, Semaphore and BIND. In Gitea it is called **hermes** (the name on the Runners page and in job logs); the VM, DNS name and inventory use its job, `runner`.

## What is where

| What | Where |
|---|---|
| The stack | `compose.yaml` and `config.yaml` here, copied to `/srv/gitea-runner` on the VM by [`ansible/playbooks/docker/gitea-runner`](../../../ansible/playbooks/docker/gitea-runner/main.yaml) |
| Registration token | `.env.sops` here (`REGISTRATION_TOKEN`), decrypted on Athena at deploy time; on the VM only for the length of the run |
| Login for the CI image | `docker-config.json.sops` here, a Gitea token that can only pull images (`scripts/gitea-registry-logins.sh`); on the VM in `/srv/gitea-runner/docker-config`, root only |
| Registration | `/srv/gitea-runner/data/.runner` on the VM (written on first start; after that the token is not used) |
| Gitea | `http://10.10.10.8:3000` (Athena on the LAN) |

The VM keeps no checkout of this repo, no SOPS key and no SSH key. Jobs run in throwaway containers without the Docker socket (`docker_host: "-"`), and anything they need comes from Gitea per job (the repo, the secrets of that workflow). A job that broke out of its container would still find nothing on the VM to push with or decrypt.

The runner is registered to this repo only (Repo → Settings → Actions → Runners), not instance-wide: other repos on Gitea can't send it jobs.

## Build or rebuild

1. The VM: `opentofu/vms` (`tofu apply`).
2. Its base, from the Mac, in the repo root:

   ```sh
   (cd ansible && ansible-playbook playbooks/ubuntu/setup-runner/main.yaml -l runner -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519)
   ```

3. The token, once: Gitea → `hughboi/homelab` → Settings → Actions → Runners → Create new runner, then from the Mac (encrypting needs only the public key):

   ```sh
   scripts/sops-new.sh gitea-runner REGISTRATION_TOKEN
   ```

   Commit `apps/docker/gitea-runner/.env.sops`.
4. The runner: Semaphore template `gitea-runner` (`scripts/semaphore-run.sh gitea-runner`). It ends by printing the name Gitea knows it by; the Runners page shows it as Idle.

A change to `config.yaml` or `compose.yaml` reaches the VM the same way (step 4): it is never deployed on merge, because a deploy started by CI would stop the job running it.

A new registration (a new token, or the runner was deleted in Gitea): remove `/srv/gitea-runner/data/.runner` on the VM, put the new token in `.env.sops` (`scripts/sops-set.sh gitea-runner REGISTRATION_TOKEN` on Athena), and run step 4.

## How jobs run

`config.yaml`: two jobs at a time, each in a container from `docker.gitea.com/runner-images:ubuntu-*` (the labels `ubuntu-latest`, `ubuntu-24.04`, `ubuntu-22.04`), on a network act_runner makes for that job, with BIND (`10.10.10.8`) as DNS and no search domain (a failed lookup stays a DNS error). The job cache is off: no workflow uses `actions/cache`. Leftover images and volumes are removed weekly ([`docker/ci-cleanup`](../../../ansible/playbooks/docker/ci-cleanup/main.yaml)).

Things to know when writing a workflow:

- **Python is "externally managed"** (PEP 668): `pip install --break-system-packages <tool>==<version>` (the container is thrown away after the job). Pin versions so CI doesn't change under you.
- **Pin downloaded binaries by checksum**, not just by version (the Trivy step shows how): release assets do disappear and can be replaced.
- **Try a job's steps without pushing**, on the VM: `docker run --rm --dns 10.10.10.8 -v "$PWD":/repo:ro -w /repo docker.gitea.com/runner-images:ubuntu-latest bash -c '<the step>'` (from a copy of the repo).

History: the runner was part of the Gitea stack on Athena (`apps/docker/gitea`) until 2026-12-03, as the instance-wide runner Hermes.

## Backups

None, on purpose: the VM is rebuilt from code (steps above) and holds nothing that isn't in git or Gitea. It is not in any Proxmox backup job (`proxmox/backup-jobs.json`).
