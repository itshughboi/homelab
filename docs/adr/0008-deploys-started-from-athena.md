---
tags: [area/gitops, type/decision]
reviewed: 2026-12-18
---

# 8. Deploys are started from Athena; CI holds no deploy credentials

- **Status:** accepted
- **Date:** 2026-12-12

## Context

CI started the deploys itself with a Semaphore token stored as a Gitea Actions secret. Any branch pushed to the repo, before review, could read that secret, and Semaphore runs with the SSH key to every host and the age key (audit S-41). A narrower token would not help: a task's variables override everything in Ansible, connection settings included.

## Decision

CI only checks. merge-watch, a one-minute timer on Athena, notices a new green commit on `main` and starts the Semaphore deploys and applies itself, with a token that only Athena can decrypt and that travels over Athena's loopback. The scheduled jobs moved from CI to timers on Athena the same way (S-49).

## Consequences

- A malicious or mistaken branch can't deploy anything; only a merge to protected `main` with green CI can.
- A failed deploy is not retried automatically; it is re-run by pointing merge-watch back at a commit ([Deploy-On-Merge](../6-docker/Deploy-On-Merge.md)).
- Athena is now the one place that holds deploy power, which is why it is the most protected VM.
