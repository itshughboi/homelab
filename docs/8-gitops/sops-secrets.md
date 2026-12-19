---
tags: [area/gitops, type/reference]
reviewed: 2026-12-18
---

# SOPS + age: secrets in git

Every secret in this repo is committed encrypted, never in plaintext. **SOPS** encrypts the values in a file and leaves the names readable, so a diff shows which secret changed; **age** is the key pair it encrypts to. Encrypting needs only public keys, which are in the repo; decrypting needs a private key, which lives on three machines and in Vaultwarden, never in git or CI. Every secret by name: [Secrets-Inventory.md](../5-security/Secrets-Inventory.md).

## The keys

| Key | Public key starts | Private key lives | Decrypts |
|---|---|---|---|
| homelab | `age1e77n2z…` | Athena, twice (below), backup in Vaultwarden | everything |
| Mac | `age1zafqja…` | the Mac | everything except Docker (`apps/docker/`) and the network logins |
| cluster | `age1udx8rw…` | inside the Talos cluster: Secret `argocd/sops-age`, made from `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml` | the Talos apps and platform only |

The homelab key is on Athena twice, and both copies must change together if it is ever replaced:

| Path | Used by |
|---|---|
| `~/.config/sops/age/keys.txt` | `hughboi`'s shell: the scripts run by hand, the timers |
| `/etc/sops/age/keys.txt` (`640`, `hughboi:root`) | mounted into the Semaphore container, which runs as UID 1001, GID 0 and can't enter `hughboi`'s home (`750`) |

## Which files go to which keys

`.sops.yaml` (repo root) has twelve rules. SOPS uses the first rule whose `path_regex` matches the file's path, so the order matters: a `secrets.sops.yaml` under `talos/` matches rule 8, not rule 11.

| # | Files | Keys | For |
|---|---|---|---|
| 1 | `apps/docker/.*\.sops$` | homelab | Docker: `.env.sops`, and whole config files that hold secrets (`*.sops`) |
| 2 | `apps/kubernetes/talos/bootstrap/.*\.sops\.yaml$` | homelab, Mac | What exists before the cluster can decrypt: its own age key, Argo CD's repository login |
| 3 | `apps/kubernetes/talos/.*\.sops\.yaml$` | homelab, Mac, cluster | Talos apps and platform, decrypted by Argo CD (KSOPS) |
| 4-6 | `opentofu/{talos,pbs,vms}/.*\.sops\.(yaml\|json)$` | homelab, Mac | OpenTofu's Proxmox tokens and encrypted state copies |
| 7 | `opentofu/backend\.sops\.yaml$` | homelab, Mac | The OpenTofu state backend (Postgres) login and passphrase |
| 8 | `talos/.*\.sops\.yaml$` | homelab, Mac | The Talos cluster's own secrets (CAs, etcd, join tokens) |
| 9 | `ansible/.*\.sops\.yaml$` | homelab, Mac | Playbook secrets |
| 10 | `storage/truenas/.*\.sops\.yaml$` | homelab, Mac | TrueNAS apps, dataset keys |
| 11 | `.*secrets\.sops\.yaml$` | homelab | Anything else named so: the Tailscale and UniFi logins in `network/` |
| 12 | `.*\.sops\.tfvars$` | homelab | Ready, unused |

## How each kind of secret is read

| Who | Reads | How |
|---|---|---|
| Docker services | `apps/docker/<service>/.env.sops` | Semaphore on Athena decrypts on the controller and deploys over SSH (`ansible/playbooks/docker/sops-deploy/`, started by a merge: [Deploy on merge](../6-docker/Deploy-On-Merge.md)). By hand on Athena: `scripts/sops-run.sh <service> up -d` decrypts in memory and passes the values to `docker compose` as environment; no plaintext file is written |
| Talos cluster | `apps/kubernetes/talos/**/*.sops.yaml` | Argo CD's repo-server decrypts with KSOPS and the cluster key: [9-talos/08](../9-talos/08-Secrets-SOPS.md) |
| OpenTofu | `opentofu/*/…sops.yaml` | The `sops` provider (`data "sops_file"`), in memory |
| Playbooks | `ansible/**/*.sops.yaml`, `network/*/…secrets.sops.yaml` | A `sops -d --extract` task on the controller (Athena, through Semaphore), `no_log: true` |
| Scripts on Athena (drift check, scheduled jobs) | `network/*/…secrets.sops.yaml`, `ansible/semaphore/*.sops.yaml` | `sops -d --extract` with the homelab key |

`sops-run.sh` needs `sudo -E`, not `sudo`, when Docker needs root: plain `sudo` starts a fresh environment and drops the values it just exported.

## Make and change secrets

Never edit an encrypted file in a text editor, never put a value on a command line, and never print one. The scripts read values from a hidden prompt or a pipe.

| Task | Command (from the repo root) | Where |
|---|---|---|
| A new Docker service's `.env.sops` | `scripts/sops-new.sh <service> KEY [KEY...]` | any machine (needs only public keys) |
| Set or remove one key of an existing `.env.sops` | `scripts/sops-set.sh <service> KEY` (or `--delete`) | Athena (only the homelab key reads Docker files) |
| A Talos secret | `apps/kubernetes/talos/secret.sh put <dir> <namespace> <name> KEY...` | the Mac ([9-talos/08](../9-talos/08-Secrets-SOPS.md)) |
| Edit any file | `sops <file>`: opens it decrypted in `$EDITOR`, encrypts again on save | where a key that reads it is |
| A generated secret (a token, a password) | generator piped straight into `sops -e --filename-override <path> /dev/stdin > <path>`, as `secret.sh` does | anywhere |

Commit the encrypted file; the merge deploys it. Docker: CI's `sops-coverage` job fails a PR when a service's `.env.example` lists a key its `.env.sops` lacks (it compares names only, never decrypts). Talos: Argo CD applies the new Secret, and the app picks it up when it next restarts (automatic once Reloader, #743, is merged).

## Keys: set up, add, remove, replace

- **A new machine's key:** `scripts/age-setup.sh` makes `~/.config/sops/age/keys.txt` and prints the public key. Use the static `age` and `sops` release binaries, never `apt install age` (dynamically linked, fails inside Alpine containers such as Semaphore's); `ansible/playbooks/ubuntu/setup-athena` installs the right ones on Athena. Back the private key up to Vaultwarden at once.
- **Let a key read more files:** add its public key to the rules in `.sops.yaml`, then, on a machine that can already decrypt, re-wrap every matching file: `git ls-files | grep -E '\.sops(\.|$)' | xargs -n1 sops updatekeys -y`. Commit.
- **Take a key away:** remove it from `.sops.yaml`, run the same `updatekeys`, and **replace the secret values too**: the removed key can still read everything in git history.
- **Replace a compromised key:** a new key with `age-setup.sh`, swap the public key in `.sops.yaml`, `updatekeys` from a machine that still has the old one, replace the values (history again), save the new private key in Vaultwarden and, for the homelab key, in both places on Athena: `sudo cp ~/.config/sops/age/keys.txt /etc/sops/age/keys.txt` and `sudo chown hughboi:root /etc/sops/age/keys.txt && sudo chmod 640 /etc/sops/age/keys.txt`.
- **The cluster key:** only if compromised; it is re-created in the cluster from `apps/kubernetes/talos/bootstrap/sops-age.sops.yaml` ([9-talos/08](../9-talos/08-Secrets-SOPS.md)).

## Key rotation and recovery

If the homelab key and its Vaultwarden backup were both lost, nothing under `apps/docker/` or `network/` can be decrypted again; the Mac key still reads everything else. Recovery: read the values back from the running systems (`docker inspect <container> | jq '.[0].Config.Env'` for Docker), make a new key, and write each file again with `sops-new.sh`. That is why the backup matters: where it is and when it was last checked is in [Secrets-Inventory.md](../5-security/Secrets-Inventory.md). Which secrets are replaced on a schedule, and how: [5-security](../5-security/index.md).

If a plaintext secret ever lands in git history, assume it is compromised: replace it, even if the same commit deleted the file. gitleaks runs as a pre-commit hook and in CI.

## Ansible and OpenTofu secrets

A new secret for a playbook goes in a `*.sops.yaml` next to it (rule 9: homelab and Mac keys), read with a `sops -d --extract` task on the controller and `no_log: true`. OpenTofu reads its files with the `sops` provider. Nothing is kept as gitignored plaintext.

## When it fails

| Error | Cause and fix |
|---|---|
| `failed to get the data key: no key could decrypt` | No private key here that the file was encrypted to. `grep "public key" ~/.config/sops/age/keys.txt` and compare with the file's recipients (`grep recipient: <file>`). Docker files only open on Athena |
| `mac mismatch` | The file was changed outside `sops`. `git checkout <file>` and edit with `sops <file>` |
| A service starts with empty values | `scripts/sops-run.sh <service> config` shows the compose file with the values filled in (on Athena; it prints them, so not in a shared terminal). A missing key: `sops-set.sh` |
| `sops-run.sh` exits silently | A `.env` key named `UID` or `EUID` (read-only in bash). The script skips them; a modified copy must skip them before exporting, not catch the error after |
| The key is somewhere else | `export SOPS_AGE_KEY_FILE=/path/to/keys.txt` |
