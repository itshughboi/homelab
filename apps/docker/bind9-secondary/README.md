---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

# BIND9 secondary (ns2)

The second DNS server: BIND on the Le Potato (`10.10.10.9`, `bootstrap/le-potato`) with copies of Athena's zones, and its own Unbound for outside names, so DNS keeps answering when Athena or pve-srv-1 is down. Design: `docs/1-networking/DNS-Design.md`, phase 6.

## How it works

- **Zones:** `named.conf.local` makes ns2 a secondary of `hughboi.cc` and `10.10.10.in-addr.arpa`. Athena sends a NOTIFY on every change and ns2 pulls it with the key `ns2-transfer`. Records are only ever changed on Athena (`scripts/dns-records.sh`, ExternalDNS).
- **Outside names:** Unbound from Ubuntu's package (`unbound.conf`), Quad9 over DNS-over-TLS on `127.0.0.1:5335`, like Athena's sidecar.
- **Options:** `named.conf.options` is Athena's with three differences (no transfers out, no NOTIFYs, Unbound on the host). A change to one belongs in the other.
- **The key:** `apps/docker/bind9/named.conf.transfer.sops`, made and rotated by `apps/docker/bind9/transfer-key.sh`; both deploys install it.

## Deploy

Semaphore template `bind9-secondary-deploy` (`ansible/playbooks/docker/bind9-secondary-deploy`). Until ns2 is live, a merge here only warns (`manual` in `apps/docker/deploy-targets.txt`).

## Check it

```sh
dig @10.10.10.9 hughboi.cc SOA +short        # the same serial as @10.10.10.8
dig @10.10.10.9 athena.hughboi.cc +short     # 10.10.10.8
dig @10.10.10.9 isc.org +dnssec | grep flags # "ad"
```
