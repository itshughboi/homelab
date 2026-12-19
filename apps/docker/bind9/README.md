---
tags: [area/docker, type/readme]
reviewed: 2026-12-18
---

### Image (2026-10-20: BIND 9.20)

`ubuntu/bind9:9.20-26.04_stable` (pinned by digest in `compose.yaml`) is an Ubuntu **rock**: no shell, no `docker-entrypoint.sh`, and **Pebble** (a small service manager) starts `named`. That changes how you pass options:

- `command: ["--verbose", "--args", "dns-server", "-g", "-4", ";"]`: `--verbose` makes Pebble print named's log to stdout (Docker → Loki); `--args dns-server … ;` replaces named's default flags.
- **`-4` is required here.** Athena has no IPv6 route. BIND 9.20 lowered `max-recursion-queries` to 32, and without `-4` that budget is spent on unreachable IPv6 servers, so some cold-cache lookups (cloudflare.com) SERVFAIL. Found in a sandbox test before the upgrade.
- There's no shell, so use the binaries directly: `docker exec bind9 named-checkconf -z`, `docker exec bind9 rndc reconfig`. (`dig` isn't in the image; use the host's.)
- The old image's `BIND9_USER` variable no longer exists: named runs as the container user.

Test a new image without touching production: run it with `--network host` on a **copy** of the config whose `named.conf.options` listens on another port (`listen-on port 5300 { 10.10.10.8; };`, `listen-on-v6 { none; };`, its own stats port, `controls { };`), then `dig @10.10.10.8 -p 5300 …` for the zone, recursion, and DNSSEC (`isc.org` must have the `ad` flag, `dnssec-failed.org` must SERVFAIL).

### Outside names: the Unbound sidecar

BIND9 doesn't walk the DNS tree itself any more (`forward only` in `named.conf.options`): outside names go to the **Unbound sidecar** (`unbound` in `compose.yaml`, config `unbound.conf`, loopback `127.0.0.1:5335`), which sends them to **Quad9 over DNS-over-TLS** on one reused connection and validates DNSSEC (BIND validates too). It is the only forwarder: dock-prod's Unbound was a second one until 2026-12-15 and was retired with the Docker AdGuard. Why a sidecar and not BIND's own DoT: BIND opens a TLS session per query (345 ms per cold lookup vs 151 ms through Unbound, measured 2026-10-20) and its image has no CA certificates. A changed `unbound.conf` reaches it through `bind9-deploy`, which recreates the sidecar when the file's hash changes. Unbound logs each failed lookup (SERVFAIL) with its reason (`log-servfail`), nothing per query: `docker logs bind9-unbound`, or Loki.

```sh
dig +short @127.0.0.1 -p 5335 txt proto.on.quad9.net   # on Athena: "dot"
dig +short @10.10.10.8 txt proto.on.quad9.net           # through BIND: "dot"
docker exec bind9-unbound unbound-control list_forwards
```

### The secondary on ns2

Both zones are copied to the second BIND on ns2 (`apps/docker/bind9-secondary`): `named.conf.local` allows zone transfers with the key `ns2-transfer` and sends ns2 a NOTIFY on every change. The key is `named.conf.transfer.sops` (made and rotated by `transfer-key.sh`); `bind9-deploy` decrypts it into `/home/hughboi/bind9/config/named.conf.transfer`, which `named.conf` includes.

Two keys may change records. `tsig-key` (config/named.conf.key on Athena) changes anything in the zone: `scripts/dns-records.sh` and OpenTofu use it, from Athena only. `externaldns` is the Talos cluster's ExternalDNS key and BIND lets it change only talos.hughboi.cc and the names under it (`named.conf.local`, update-policy; audit S-15); bind9-deploy installs it from named.conf.externaldns.sops and checks the limit on every deploy. Make or rotate it with `apps/docker/bind9/externaldns-key.sh` (writes the BIND half and the cluster's Secret from one secret, both encrypted).

### Query log

`querylog yes`: every query (client, name, type) goes to stderr → Loki (kept **7 days**, the `retention_stream` in `monitoring/loki/config.yaml`) → Grafana **DNS** dashboard. Pause it with `docker exec bind9 rndc querylog off` (`on` to resume); it's back on at the next restart. named reads `querylog` only at startup: a config-only deploy (`rndc reconfig`) doesn't change it, so `bind9-deploy` applies the configured state with `rndc querylog on|off` after a reconfig.

### Deploying a change

The config files here (`named.conf*`) are the source of truth; the live copies are in `/home/hughboi/bind9/config` (see Permissions). Change them in git and merge: the pipeline then starts the **`bind9-deploy`** playbook by itself (Semaphore template `bind9-deploy`, started by `scripts/deploy-on-merge.sh`; by hand `scripts/semaphore-run.sh bind9-deploy`, or `ansible-playbook playbooks/docker/bind9-deploy/main.yaml -l athena` from `ansible/`). It rehearses the change in a sandbox on port 5300, switches, checks zone/recursion/DNSSEC/TSIG and rolls back by itself on any failure: [bind9-deploy](../../../ansible/playbooks/docker/bind9-deploy/README.md). `-e preflight_only=true` runs the rehearsal alone. Never edit the live files by hand: the playbook refuses to overwrite a host that differs from git.

### Permissions

named runs as **root** (`user: root` in compose): binding port 53 with host networking needs it, and named must be able to write zone journals (`zones/*.jnl`, ExternalDNS's dynamic updates) in the root-owned config directory.

**Own the config directory as root**: the container's root maps to real UID 0 on the host, so `chown root:root` is sufficient. The real bind mount is `/home/hughboi/bind9/config` (not a path relative to this repo checkout: `bind9-deploy` copies `named.conf`, `named.conf.local` and `named.conf.options` from this folder into it; the zones and key files live only on the host):
```sh
sudo chown -R root:root /home/hughboi/bind9/config
sudo chmod 755 /home/hughboi/bind9/config
sudo chmod 644 /home/hughboi/bind9/config/*.conf /home/hughboi/bind9/config/*.bind /home/hughboi/bind9/config/*.txt
sudo chmod 755 /home/hughboi/bind9/config/zones
# Tighten key files — should not be world-readable
sudo chmod 600 /home/hughboi/bind9/config/named.conf.key /home/hughboi/bind9/config/rndc.conf
```

`cache` (`/var/cache/bind`) is a Docker-managed **named volume**, not a host bind mount — there's no host-side directory to `chown` for it. If cache permissions ever need fixing, do it from inside a throwaway container: `docker run --rm -v bind9_cache:/data alpine chown -R 0:0 /data`.

Verify it started cleanly:
```sh
sudo docker compose logs bind9 | tail -5
dig @10.10.10.8 google.com +short
```

***

### DNS Chain
Which DNS server a client uses is decided by its network's **UniFi DHCP** setting:

| Clients | DNS server | Local names (`*.hughboi.cc`) | Everything else |
|---|---|---|---|
| Management, OOB, Talos, Tailscale, WireGuard | **BIND9** 10.10.10.8 only | answered by BIND9 (authoritative) | forwarded to the Unbound sidecar, which sends it to Quad9 over DNS-over-TLS; DNSSEC-validated |
| IoT, Home, Guest, Torrent, Provisioning | **Quad9** 9.9.9.9, 149.112.112.112 | not resolved (by design) | Quad9 |

BIND9 and AdGuard never forward to each other (AdGuard asks BIND for `hughboi.cc` only). No network gets AdGuard as a fallback for BIND (removed from Talos and Tailscale 2026-12-01).

BIND9 refuses every network outside the first row (`home-vlans` in `named.conf.options`, trimmed 2026-11-27). The firewall blocks those networks from reaching it as well.


### Authoritative (local)
- Bind9 is authoritative for **hughboi.cc** and **10.10.10.in-addr.arpa**
    - Question: What is gitea.hughboi.cc?
    - Bind9 checks if it has that zone. Since it does, it replies with the A/AAAA/CNAME record
- ExternalDNS on the Talos cluster and `scripts/dns-records.sh` (records in `network/dns/hughboi.cc.tsv`; the Terraform BIND code is retired) write records with RFC 2136 dynamic updates, signed with the TSIG key (`update-policy`). Zone transfers (AXFR) also need the key (`allow-transfer`); unsigned transfers and updates are refused


### Never hand-edit the zone file

`hughboi.cc` has an `update-policy`, so BIND treats it as dynamic (`rndc zonestatus hughboi.cc` shows `dynamic: yes`): records arrive as signed updates and BIND keeps them in a journal (`zones/*.jnl`). A hand-edited zone file is silently ignored: `rndc reload` reports success and keeps serving the old data (it did, for hours, in 2026). Change records in `network/dns/hughboi.cc.tsv` instead. If the file really must be edited, wrap the reload:

```sh
docker exec bind9 rndc freeze hughboi.cc
```

```sh
docker exec bind9 rndc reload hughboi.cc
```

```sh
docker exec bind9 rndc thaw hughboi.cc
```

Then check the serial changed: `docker exec bind9 rndc zonestatus hughboi.cc`.

### Recursive (external)
- Forward only (`forwarders` + `forward only` in `named.conf.options`): Bind9 no longer walks the tree from the root servers itself, see "Outside names: the Unbound sidecar" above
    - Question: What is google.com IP?
    - Bind9 sees it is not a zone it is authoritative for, so it asks the Unbound sidecar (`127.0.0.1:5335`)
    - Unbound asks Quad9 over DNS-over-TLS
    - Bind9 returns the answer and then caches it
    - Subsequent queries will be answered immediately by the Bind9 cache
- DNSSEC: `dnssec-validation yes` with explicit root `trust-anchors` (KSK-2017 and KSK-2024) in `named.conf.options`, because the image's built-in key predates the 2026 root KSK rollover


### Monitoring
- `bind-exporter` (in `compose.yaml`) reads BIND9's loopback-only statistics channel (`127.0.0.1:8053`) and serves Prometheus metrics on `10.10.10.8:9119`; the Talos cluster's Prometheus scrapes it (job `bind9`)
- Statistics groups: `server,view` only. BIND 9.20 removed `tasks` (a 404), and one failing group makes the exporter report `bind_up 0` for everything
- The cluster's blackbox exporter also queries BIND9 every 30-60s: `hughboi.cc SOA` (alert `DNSServerDown`) and `cloudflare.com A` (alert `DNSRecursionFailing`)



### Root Files
- No root hints: the Unbound sidecar forwards to Quad9 over DNS-over-TLS and never walks the tree from the root servers.