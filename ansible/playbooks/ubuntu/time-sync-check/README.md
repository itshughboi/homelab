---
tags: [area/ansible, type/readme]
---

# time-sync-check

Verifies NTP time synchronization status across all hosts and alerts on excessive drift.

## What it does

Checks that chrony or systemd-timesyncd is active and synchronized, then measures current drift. Sends ntfy alert if drift exceeds the threshold.

| Drift | Status |
|---|---|
| < 500 ms | OK |
| 500 ms – 2 s | Warning |
| > 2 s | Critical |

## Run

```sh
(cd ansible && ansible-playbook playbooks/ubuntu/time-sync-check/main.yaml)   # by hand from the Mac
```

## Schedule

Not scheduled: there is no Semaphore template for it and it is not in `ansible/semaphore/scheduled-jobs.tsv`; run it by hand. It checks the hosts in the Ansible inventory only (the Talos nodes are not in it; k3s is retired). Why time matters:
- TLS certificate validation fails with large drift
- Prometheus metric timestamps become unreliable

Drift spikes can happen after a VM live-migration or host power event when the VM clock doesn't resync quickly.
