---
tags: [area/docker, type/readme]
---

# Edge: the front door

Traefik and nothing else, on the edge VM (`10.10.10.14`, VM 114, `opentofu/vms`). It has no Docker socket: every route is in [`dynamic/routes.yaml`](dynamic/routes.yaml). Why it exists and where it is going: [docs/Roadmap.md](../../../docs/Roadmap.md), Phase 4.

> [!NOTE] In use since 2026-12-15
> `*.hughboi.cc` points here (`network/dns/hughboi.cc.tsv`). To go back to dock-prod's Traefik, revert that file's change: every device follows within five minutes, but dock-prod's Traefik only serves its own apps and the torrent VM's: its old routes to Gitea, Semaphore, TrueNAS, UniFi and Synology were removed on 2026-12-18, because they skipped the login here (#798, H3). With the edge down, use those by address.

## Day to day

- **Add or change a route:** edit `dynamic/routes.yaml`, merge. Traefik watches the folder, so it is live once the checkout has pulled (the deploy does that), with no restart.
- **A name that still lives on dock-prod:** it needs nothing here. The last route (`dock-prod`) passes every name without a route of its own to dock-prod's Traefik. When an app moves, give its name a route here and it stops going to dock-prod.
- **Static settings** (`traefik.yaml`, `compose.yaml`): a merge restarts the container, a few seconds.
- **Dashboard:** https://edge.hughboi.cc, behind the Pocket ID login (read-only: routers, services, which certificate). The central Prometheus UI is https://prometheus.hughboi.cc, the same way.

## Check it

```sh
curl -sS -o /dev/null -w '%{http_code}\n' --resolve grafana.hughboi.cc:443:10.10.10.14 https://grafana.hughboi.cc/login
```

```sh
curl -sS -o /dev/null -w '%{http_code}\n' --resolve jellyfin.hughboi.cc:443:10.10.10.14 https://jellyfin.hughboi.cc/health
```

The first is answered here (200), the second is passed to dock-prod (200). `--resolve` asks this Traefik whatever DNS says. Before a cutover, check every name dock-prod serves this way, and a browser too: curl opens a connection per name, a browser reuses one for several (2026-12-15).

## Keep in mind

- The certificate is a wildcard from Let's Encrypt (Cloudflare DNS challenge, the token in `cf_api_token.txt.sops`, the same one dock-prod's Traefik uses). It lives in the Docker volume `edge_acme`; if the volume is lost, Traefik gets a new one.
- Who may reach ports 80, 443 and 8082: `published_ports_allow` in `ansible/inventories/host_vars/edge.yaml` (playbook `docker/published-ports-firewall`).
- A backend with its own firewall must let `10.10.10.14` in before its route works here: the monitor VM does (`ansible/inventories/host_vars/monitor.yaml`).
- Logs go to the journal and from there to Loki (`ansible/playbooks/ubuntu/log-shipper`). Metrics: job `traefik`, instance `edge`.
