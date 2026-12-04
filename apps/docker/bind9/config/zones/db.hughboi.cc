; SEED ONLY. This file is what BIND starts from on a host that has no zone yet. It is NOT how
; records are changed: the zone is dynamic, BIND ignores edits to this file, and bind9-deploy does
; not deploy it. The records live in network/dns/hughboi.cc.tsv and are applied as signed updates
; (scripts/dns-records.sh, Semaphore template dns-records, automatically on merge).
; After building BIND from this seed: run the template dns-records with apply=true.
; Kept roughly in step with that file so a fresh server starts close to the truth (2026-11-30).
$TTL    3d                                                          ; 3 day TTL cached records 

                                                                    ; **State of Authority** (SOA) = metadata for the zone 
@       IN      SOA     ns1.hughboi.cc. admin.hughboi.cc. (
                        2026113001  ; Serial (YYYYMMDDNN)           ; change every time I edit zone
                        1w          ; Refresh (1 week)              ; checks updates from secondary DNS server at this interval
                        1d          ; Retry (1 day)                 ; if refresh fails, retry daily
                        4w          ; Expire (4 weeks)              ; if no refresh succeeds for 4 weeks, discard data
                        1w )        ; Negative Cache TTL (1 week)   ; how long NXDOMAIN (nonexistent) responses are cached

                                                                    ; **Nameserver definition**
@       IN      NS      ns1.hughboi.cc.                             ; says the authoritative nameserver for hughboi.cc is **ns1.hughboi.cc**


                                                                    ; A records for the domain
@                   IN      A       10.10.10.10                     ; root domain hughboi.cc (Traefik)
ns1                 IN      A       10.10.10.8                      ; Bind9 on Athena
*                   IN      A       10.10.10.10                     ; Wildcard for subdomains of hughboi.cc -> Traefik

                                                                    ;production-servers
pve-srv-1           IN      A       10.10.10.1
pve-srv-2           IN      A       10.10.10.2
pve-srv-3           IN      A       10.10.10.3
pve-srv-4           IN      A       10.10.10.4
truenas             IN      A       10.10.10.10                     ; web UI via Traefik (valid cert) -> 10.10.10.5; the box itself: 10.10.10.5
pbs                 IN      A       10.10.10.6                      ; Proxmox Backup Server itself: own certificate, 443 forwarded to 8007 on the host (no Traefik)
athena              IN      A       10.10.10.8                      ; Ansible, Gitea, Semaphore, Bind9
bind9               IN      A       10.10.10.8                      ; alias — Bind9 lives on Athena
gitea               IN      A       10.10.10.10                     ; app runs on Athena, but points at Traefik (dock-prod) so LAN/VPN/public clients all route through it the same way — Traefik proxies to 10.10.10.8:3000 via apps/docker/traefik/data/config.yml
semaphore           IN      A       10.10.10.10                     ; same as gitea — Traefik proxies to 10.10.10.8:3001
dock-prod           IN      A       10.10.10.10                     ; Docker host, Traefik




; ------------------------------------------------------------------------------------------------

; CNAME Records (if you have subdomains or aliases)
www                 IN      CNAME   @                               ; www.hughboi.cc points to @ (main domain)

; MX Records (if you have mail servers)

; PTR Records (optional, for reverse DNS lookups if needed)
;These should be in a reverse zone file!!!!!!
; 10.10.10.10       IN      PTR     www.hughboi.cc.
; 10.10.10.210      IN      PTR     mail.hughboi.cc.

; Any additional records
; Define TXT records if needed for verification or SPF
; @                 IN      TXT     "v=spf1 ip4:10.10.10.0/24 -all"

; Additional records (for mail, VPN, or other services)

