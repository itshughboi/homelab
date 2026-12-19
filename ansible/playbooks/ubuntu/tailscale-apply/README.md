---
tags: [area/ansible, type/readme]
---

# tailscale-apply: the tailnet follows main

A merge to main that changes `network/tailscale/policy.hujson` or `network/tailscale/dns.json` is applied to the live tailnet by this playbook, started by the pipeline. Nobody runs `--apply` from a laptop any more (it still works there, as the way in when Athena is down).

| Step | Where | What |
|---|---|---|
| Plan | CI job `tailscale`, on the pull request | Tailscale validates the policy; the log shows what the merge would change. Read-only client. |
| Apply | merge-watch on Athena, after the merge and only when every check passed | `scripts/apply-on-merge.sh` asks Semaphore to run this playbook with `what=policy` or `what=dns` and waits; a failed apply pings ntfy (topic `ci`). |
| The work | Athena | Pull main, then `scripts/tailscale-<what>.sh --apply` with the write client from `network/tailscale/apply-secrets.sops.yaml`. |
| Watch | Athena, hourly | The drift check compares live and git again. |

Where the credentials are: CI holds only the read-only Tailscale client; the token that starts the Semaphore task is in SOPS on Athena (merge-watch). The client that can change the tailnet is in SOPS and only Athena can decrypt it.

## Setup, once

1. On the Mac: `scripts/tailscale-apply-secret.sh` (asks for the `homelab-policy` client secret, hidden), commit `network/tailscale/apply-secrets.sops.yaml`.
2. Semaphore: a task template named `tailscale-apply`, playbook `ansible/playbooks/ubuntu/tailscale-apply/main.yaml`, the same inventory, repository and environment as `sops-deploy`, survey variables `what` and `sha`.
3. Nothing in Gitea: the job uses the existing `SEMAPHORE_API_TOKEN` secret.

## After an apply: formatting

Tailscale saves the policy in its own formatting. If that differs from the file in git, the playbook says so and the drift check reports `tailscale-policy` until it is fixed: on the Mac, `scripts/tailscale-policy.sh export`, commit, merge (that merge applies nothing new; the content is the same).

## Not applied by the pipeline

Device tags and approved routes (`devices.tsv`): Tailscale lets only a person set a tag, so `scripts/tailscale-devices.sh --apply NAME` stays a command you run.
