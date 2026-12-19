---
tags: [area/ansible, type/readme]
---

# ssl-cert-expiry

Checks TLS certificate expiry on all homelab HTTPS endpoints and alerts before they expire.

## What it does

Probes each endpoint with `openssl s_client`, extracts the `Not After` date, and calculates days remaining. Sends ntfy notification for certs expiring within the warning window.

| Days remaining | Alert level |
|---|---|
| ≤ 30 | Warning |
| ≤ 14 | Critical (urgent ntfy) |

## Run

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/ssl-cert-expiry/main.yaml)   # by hand from the Mac
```

## Endpoints checked

All `*.hughboi.cc` services — defined in the `endpoints` var in the playbook. Add new services there as you deploy them.

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `ansible/semaphore/scheduled-jobs.tsv`; run it by hand. The certificates renew by themselves (Traefik on dock-prod, cert-manager in the cluster) — this catches a renewal failure before users see browser certificate warnings. The `endpoints` list in the playbook still names retired services (`gatus`, `portainer`, `wazuh`); those probes fail until the list is cleaned up.

## Notes

Runs on `localhost` (the Ansible controller) — no SSH needed. All checks are outbound HTTPS probes.
