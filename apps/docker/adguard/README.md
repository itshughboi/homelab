# AdGuard Home + Unbound

> [!NOTE] Deployment paths
> This repo checkout is canonical — production runs the stack from
> `apps/docker/adguard/compose.yaml`. App code (compose + unbound configs) is
> git-tracked here; runtime data lives outside the repo under
> `/home/hughboi/data/adguard/`:
> - `conf/AdGuardHome.yaml` — AdGuard config (bind mount; holds the admin
>   login's bcrypt hash, so this path is not committed)
> - `work/` — AdGuard runtime working dir
> - `unbound/var/root.key` — unbound DNSSEC auto-trust-anchor (writable)
>
> Unbound's `unbound.conf`, `forward-records.conf`, and `root.hints` are mounted
> read-only from `./unbound/` in this repo. This Docker instance is the one LAN
> clients use; k3s was never built, and a second AdGuard runs on the Talos cluster — see
> docs/6-docker/index.md.

> [!IMPORTANT] Unbound listens on port 5335, not 53
> `unbound.conf` sets `interface: 0.0.0.0@5335`, so unbound listens on **5335**
> *inside* the container. Two consequences that have bitten this stack:
> - **Host port mapping is `5335:5335`** (not `5335:53`). The old `5335:53`
>   mapped the host port to a dead container port — it only ever appeared to
>   work because AdGuard reaches unbound over the docker network
>   (`192.168.100.10#5335`), which bypasses the host mapping entirely.
> - **The healthcheck uses `drill` on port 5335.** The `mvance/unbound` image
>   ships `drill` (ldns), not `dig`, and querying port 53 hits nothing. The old
>   `dig ... -p 53` healthcheck could never pass, so the container sat
>   "unhealthy" indefinitely despite resolving fine.

> [!NOTE] DNS monitoring / alerting
> The container healthcheck is only a local Docker/Portainer signal. Alerting is in the central
> monitoring stack on dock-prod: uptime checks resolve through the full AdGuard chain (`10.10.10.10:53`) and
> Unbound directly (`10.10.10.10:5335`), and check that lookups leave over DNS-over-TLS; failures
> go to ntfy first and Discord second (`apps/docker/promgraftail/prometheus/uptime-targets.yaml`). Gatus did this
> before (retired, `apps/docker/_sunset/gatus`).

> [!NOTE] Deploy flow (GitOps)
> Changes are **commit → push to Gitea → merge → deploy**. This stack is the one Docker service on dock-prod that a merge does **not** deploy (mode `manual` in `apps/docker/deploy-targets.txt`): it is the DNS for the whole LAN and needs a checked rollout like `bind9-deploy`, which is not written yet. Deploy on dock-prod by hand:
> ```sh
> cd ~/homelab && git pull --ff-only && cd apps/docker/adguard
> docker compose up -d                  # recreates only what changed
> docker compose restart unbound        # only if just unbound.conf changed: it's a single-file
>                                       # bind mount, and git replaces the file (new inode)
> ```
> Then run the checks in "Unbound: health" below. Editing files directly on the
> host without committing leaves the tree dirty and makes the next `git pull`
> fail ("Local modifications exist in the destination"). Always commit + push first.

### Adguard Installation
1. Remove stub listener on linux host
```sh
sudo nano /etc/systemd/resolved.conf
```
```sh
#LLMNR=no
#Cache=no-negative
#CacheFromLocalhost=no
DNSStubListener=no
#DNSStubListenerExtra=3
#ReadEtcHosts=yes
```
^^ Uncomment DNSStubListener=yes & set the value to 'no'
```
sudo systemctl restart systemd-resolved
```

!! Unbound configs are now git-tracked in `./unbound/` and mounted read-only by
`compose.yaml` — no manual copying to a data dir is needed anymore. The three
files, and how they're used:
1. `unbound/unbound.conf` — always mounted (the main config).
2. `unbound/forward-records.conf` — **what's active now**: `unbound.conf` includes it, and it forwards everything to Quad9 over DNS-over-TLS.
3. `unbound/root.hints` — root-server recursion, the earlier setup. Still mounted, but `unbound.conf` no longer reads it.

(Only the writable runtime dir `var/` — holding the DNSSEC `root.key` — lives
outside the repo, under `/home/hughboi/data/adguard/unbound/var`.)


## Internal names (`hughboi.cc`)

AdGuard forwards `hughboi.cc` to BIND9 on Athena and has no DNS rewrites: upstream line
`[/hughboi.cc/]10.10.10.8` above the Unbound line, plus the custom filtering rule `@@||hughboi.cc^`
(the HaGeZi DNS Rebind Protection list otherwise answers `0.0.0.0` for internal names). Why and how
to check: [DNS design](../../../docs/1-networking/DNS-Design.md#internal-names-through-adguard-forward-to-bind-never-rewrite).
AdGuard's config isn't in git (`/home/hughboi/data/adguard/conf/AdGuardHome.yaml`), so these
live in the UI.

## Unbound
- Caching DNS server between AdGuard and Quad9. It forwards over DNS-over-TLS and validates DNSSEC (it used to recurse from the root servers itself; why that changed: `docs/1-networking/DNS-Design.md`)

### IPv4 only (`do-ip6: no`) and quiet logs (`verbosity: 1`)

dock-prod has **no IPv6 route**, and neither has the container. With `do-ip6: yes`, Unbound also
sends to the IPv6 addresses of the root/TLD servers, gets no answer, and runs out of its
per-lookup send budget: the log shows `request has exceeded the maximum number of sends with 33`
and the client gets **SERVFAIL**. Found 2026-10-20 while debugging CI downloads:

- Production Unbound: 692 SERVFAILs in 24 h, led by the root itself (`. NS`), `cloudflare.com`,
  root-server addresses; `release-assets.githubusercontent.com` failed 5/5 through AdGuard.
- A/B test (two throwaway Unbound containers, same image and config, cold cache, 45 names):
  `do-ip6: yes` → 17 SERVFAIL, 0.42 s average recursion; `do-ip6: no` → **0 SERVFAIL, 0.20 s**.
- Cache hits (~95%) hid most of it: every cache miss had about a 1-in-3 chance to fail, which looks
  like random "site can't be reached" on the networks that use AdGuard.

Same trap as BIND9 on Athena (it runs with `-4`). If dock-prod ever gets IPv6, test before
turning `do-ip6` back on. `verbosity: 3` had also written a 3.3 GB container log in 5 days (the
container now logs to Loki with a size-capped local copy).

### Unbound: health

```sh
docker exec unbound unbound-control get_option do-ip6              # no
docker exec unbound unbound-control stats_noreset | grep -E 'requestlist.exceeded|recursion.time.avg'
for n in isc.org nlnetlabs.nl tailscale.com quay.io mozilla.org; do
  dig +time=5 +tries=1 @10.10.10.10 $n | grep -o 'status: [A-Z]*'; done   # all NOERROR
dig @10.10.10.10 -p 5335 cloudflare.com +short                       # Unbound directly
```

Roll back: `git revert` the change, merge, deploy as above. Emergency on the host:
`git checkout <previous commit> -- apps/docker/adguard && docker compose up -d && docker compose restart unbound`
(then `git checkout main -- apps/docker/adguard` once the revert is merged, so the tree is clean).
1. Inside Adguard UI -> DNS Forwarder
- Set this to be the docker IP we created for unbound. In my example, I will use **192.168.100.10**
2. Test resolution again


### DoT (in use)

> This is how the stack runs today: `unbound.conf` includes `forward-records.conf` and has no `root-hints` line. The notes below were written when it was still an option.

> [!NOTE] Include forward-records.conf and comment out root-hints on unbound.conf
> DoT isn't possible with root server, so need to disable it (commentroot-hints: "/opt/unbound/etc/unbound/root.hints") and uncomment (
    #include: /opt/unbound/etc/unbound/forward-records.conf)

- I have to pick between using DoT with forwarders to something like Quad9 or Cloudflare over port 853, or having Unbound query root servers directly, but that's all unencrypted plaintext (port 53).

If I want to do DoT, essentially I need to add a 'forward-records.conf' file where unbound has a volume mounted. Then in the unbound.conf comment the root hints, and uncomment the **include: "/opt/unbound/etc/unbound/forward-records.conf"**

*forward-records.conf*
```
forward-zone:
    # Forward all queries (except those in cache and local zone) to
    # upstream recursive servers
    name: "."
    # Queries to this forward zone use TLS
    forward-tls-upstream: yes

    # https://dnsprivacy.org/wiki/display/DP/DNS+Privacy+Test+Servers

    ## Cloudflare
    #forward-addr: 1.1.1.1@853#cloudflare-dns.com
    #forward-addr: 1.0.0.1@853#cloudflare-dns.com
    #forward-addr: 2606:4700:4700::1111@853#cloudflare-dns.com
    #forward-addr: 2606:4700:4700::1001@853#cloudflare-dns.com

    ## Cloudflare Malware
    # forward-addr: 1.1.1.2@853#security.cloudflare-dns.com
    # forward-addr: 1.0.0.2@853#security.cloudflare-dns.com
    # forward-addr: 2606:4700:4700::1112@853#security.cloudflare-dns.com
    # forward-addr: 2606:4700:4700::1002@853#security.cloudflare-dns.com

    ## Quad9
    forward-addr: 9.9.9.9@853#dns.quad9.net
    forward-addr: 149.112.112.112@853#dns.quad9.net
    forward-addr: 2620:fe::fe@853#dns.quad9.net
    forward-addr: 2620:fe::9@853#dns.quad9.net

```

TL;DR
- today: `unbound.conf` + `forward-records.conf`, everything forwarded to Quad9 over DoT, IPv4 only. `root.hints` is not read any more



#### Update Root.Hints
- Not needed while Unbound forwards (the file is not read). If root recursion ever comes back: update every few months << automate this (Ansible + a timer)



### TO document
1. how to getdnssec working with the key files << how to generate
2. figure out if i should move or set more permissive things on the unbound.log that is getting snatched by promtail
3. play around with adguard log levels for loki
4. automate root.hints update with Ansible
5. ~~how to have these ci/cd oriented and then apply to container so i can push changes, commit, apply, rebuild.~~ DONE for every other service (merge = deploy through Semaphore); this stack is still pulled and started by hand (see the "Deploy flow" note at the top).
6. lock down key files for bind9 to least access
7. update my records
8. Automate root hints file every few months or so