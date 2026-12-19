---
tags: [area/dns, type/readme]
reviewed: 2026-12-19
---

# DNS records

`hughboi.cc.tsv` holds every record of `hughboi.cc` inside the lab: one line each, with name, lifetime, type, value and a note. A merge applies it to BIND on Athena with signed updates; the hourly drift check alerts when BIND and the file differ.

- Add a name: a line here, then the route that answers to it ([`apps/docker/edge`](../../apps/docker/edge/README.md), or an IngressRoute in the cluster).
- Names under `talos.hughboi.cc` are not here: ExternalDNS writes those from the cluster.
- Nothing here is on the internet: the public zone at Cloudflare only proves ownership for certificates.

How DNS works in the lab: [DNS-Design.md](../../docs/1-networking/DNS-Design.md).
