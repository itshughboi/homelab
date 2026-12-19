---
tags: [area/security, type/decision]
reviewed: 2026-12-18
---

# 5. Secrets in git with SOPS and age

- **Status:** accepted
- **Date:** 2026-10-20 (one system for everything, including the cluster)

## Context

Secrets lived in `.env` files on hosts and in hand-made Kubernetes Secrets: not in git, so a rebuild meant typing them in again, and nothing showed what existed. The k3s design used Sealed Secrets for the cluster and something else for Docker: two systems.

## Decision

Every secret is committed encrypted with SOPS to age keys: Docker `.env.sops`, Talos `*.sops.yaml` (decrypted in the cluster by Argo CD with KSOPS), OpenTofu, Ansible and network logins. `.sops.yaml` says which key reads which files. Three keys: the homelab key on Athena, the Mac's, and the cluster's (Talos files only). No Vault, no Sealed Secrets, no plaintext in git or on CI. Secrets are made by scripts that pipe values straight into sops.

## Consequences

- A rebuild needs the age key back and nothing else typed in; [8-gitops/sops-secrets.md](../8-gitops/sops-secrets.md).
- Losing the homelab key and its Vaultwarden backup makes the Docker and network secrets unreadable: the backup is critical ([Vaultwarden-Checklist](../5-security/Vaultwarden-Checklist.md)).
- Diffs show which secret changed, never its value.
