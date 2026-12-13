# AdGuard + Unbound by hand

Last checked against the automation: 2026-12-08. The host setting comes from `ansible/playbooks/docker/host-settings` and the Unbound files from git ([README.md](README.md)); these are the steps without that.

## Port 53 on a fresh host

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

Unbound configs are now git-tracked in `./unbound/` and mounted read-only by `compose.yaml` — no manual copying to a data dir is needed anymore. The three files, and how they're used:
1. `unbound/unbound.conf` — always mounted (the main config).
2. `unbound/forward-records.conf` — **what's active now**: `unbound.conf` includes it, and it forwards everything to Quad9 over DNS-over-TLS.
3. `unbound/root.hints` — root-server recursion, the earlier setup. Still mounted, but `unbound.conf` no longer reads it.

(Only the writable runtime dir `var/` — holding the DNSSEC `root.key` — lives outside the repo, under `/home/hughboi/data/adguard/unbound/var`.)

## AdGuard's upstream

In the AdGuard UI, DNS settings: the upstream for everything is Unbound on the Docker network, `192.168.100.10:5335`, with `[/hughboi.cc/]10.10.10.8` above it. Test a lookup afterwards.

## DNS-over-TLS or root recursion

> This is how the stack runs today: `unbound.conf` includes `forward-records.conf` and has no `root-hints` line. The notes below were written when it was still an option.

> [!NOTE] Include forward-records.conf and comment out root-hints on unbound.conf DoT isn't possible with root server, so need to disable it (commentroot-hints: "/opt/unbound/etc/unbound/root.hints") and uncomment (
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

## root.hints

Only read if Unbound recurses from the root again: then refresh `unbound/root.hints` every few months.
