# AdGuard Home + Unbound

The DNS for the LAN, on dock-prod: AdGuard Home filters on `10.10.10.10:53` and asks Unbound (`:5335`), which forwards to Quad9 over DNS-over-TLS and checks DNSSEC. `hughboi.cc` goes to BIND9 on Athena instead. A second AdGuard runs in the Talos cluster. By hand (a fresh host, AdGuard's upstreams, DoT): [MANUAL.md](MANUAL.md).

## Deploy (by hand, on purpose)

The one Docker service a merge does **not** deploy (`manual` in `apps/docker/deploy-targets.txt`): it is the whole LAN's DNS and needs a checked rollout. Merge first, then on dock-prod:

```sh
cd ~/homelab
```

```sh
git pull --ff-only
```

```sh
cd apps/docker/adguard && docker compose up -d
```

Only if just `unbound/unbound.conf` changed (a single-file bind mount; git replaces the file):

```sh
docker compose restart unbound
```

Then check it answers:

```sh
docker exec unbound unbound-control get_option do-ip6              # no
docker exec unbound unbound-control stats_noreset | grep -E 'requestlist.exceeded|recursion.time.avg'
for n in isc.org nlnetlabs.nl tailscale.com quay.io mozilla.org; do
  dig +time=5 +tries=1 @10.10.10.10 $n | grep -o 'status: [A-Z]*'; done   # all NOERROR
dig @10.10.10.10 -p 5335 cloudflare.com +short                       # Unbound directly
```

Roll back: `git revert` the change, merge, deploy the same way. Never edit files on the host: the next `git pull` fails.

## What lives where

- In git (`./unbound/`, mounted read-only): `unbound.conf` (the config), `forward-records.conf` (Quad9 over DoT, included and in use), `root.hints` (mounted, not read since Unbound stopped recursing).
- On dock-prod, not in git, under `/home/hughboi/data/adguard/`: `conf/AdGuardHome.yaml` (holds the admin password's hash), `work/`, and `unbound/var/root.key` (DNSSEC trust anchor, written by Unbound).
- Monitoring: uptime checks resolve through AdGuard (`:53`), Unbound directly (`:5335`) and check lookups leave over DoT; failures go to ntfy, then Discord (`apps/docker/monitoring/prometheus/uptime-targets.yaml`).

## Internal names (`hughboi.cc`)

AdGuard forwards `hughboi.cc` to BIND9 on Athena and has no DNS rewrites: upstream line `[/hughboi.cc/]10.10.10.8` above the Unbound line, plus the custom filtering rule `@@||hughboi.cc^` (the HaGeZi DNS Rebind Protection list otherwise answers `0.0.0.0` for internal names). Why and how to check: [DNS design](../../../docs/1-networking/DNS-Design.md#internal-names-through-adguard-forward-to-bind-never-rewrite). AdGuard's config isn't in git (`/home/hughboi/data/adguard/conf/AdGuardHome.yaml`), so these live in the UI.

## Gotchas

- **Unbound listens on 5335 inside the container,** so the port mapping is `5335:5335` and the healthcheck uses `drill` on 5335 (the image has no `dig`). The old `5335:53` mapping and a `dig -p 53` check never worked.
- **`do-ip6: no` and `verbosity: 1`** stay while dock-prod has no IPv6 ([why](../../../docs/history/2026-10-20-unbound-ipv6-servfail.md)). `verbosity: 3` once wrote a 3.3 GB log in five days.
- **systemd-resolved's stub listener must stay off** on dock-prod (AdGuard owns port 53): `ansible/playbooks/docker/host-settings` sets it.
