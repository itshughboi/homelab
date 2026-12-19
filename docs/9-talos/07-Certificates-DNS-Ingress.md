---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 7. Ingress, certificates and DNS

Goal: `https://<app>.talos.hughboi.cc` works from any device on the LAN, with a trusted certificate, and nobody ever creates a DNS record by hand.

```text
ExternalDNS ──(RFC 2136 + TSIG)──► BIND9 10.10.10.8:  *.talos.hughboi.cc  A  10.10.30.71
cert-manager ──(DNS-01 via Cloudflare API)──► Let's Encrypt ──► wildcard cert *.talos.hughboi.cc
browser ──► 10.10.30.71:443 (Cilium L2) ──► Traefik (wildcard cert) ──► IngressRoute ──► app Service
```

Install order matters: each tool brings **CRDs** (new object types) that later objects use. By hand: install the three charts first, then apply the platform manifests (issuers, certificate, routes). Argo CD does the same with sync waves (chapter 9).

## 7.1 cert-manager

```bash
helm repo add jetstack https://charts.jetstack.io && helm repo update jetstack
helm install cert-manager jetstack/cert-manager -n cert-manager --create-namespace \
  --version v1.21.2 -f apps/kubernetes/talos/platform/cert-manager/values.yaml --wait
```

`platform/cert-manager/values.yaml`:

| Setting | Why |
|---|---|
| `crds.enabled: true` | Install the `Certificate`, `ClusterIssuer`, … types with the chart |
| `--dns01-recursive-nameservers=1.1.1.1:53,9.9.9.9:53` + `--dns01-recursive-nameservers-only` | **Split-horizon DNS**: internally BIND9 is authoritative for `hughboi.cc` and doesn't know about the TXT records Cloudflare holds. Checking propagation against public resolvers avoids "waiting for propagation" forever |
| `prometheus.servicemonitor.enabled` | Certificate expiry metrics (chapter 10) |

### Issuers (`platform/cert-manager/`)

| ClusterIssuer | What it signs with | Use |
|---|---|---|
| `selfsigned` → `talos-lab-ca` | An in-cluster CA (`talos-lab-ca` Certificate) | Internal fallback; served until Let's Encrypt works |
| `letsencrypt-staging` | Let's Encrypt staging (untrusted, generous limits) | Testing changes |
| `letsencrypt-production` | Let's Encrypt | The real wildcard |

Both Let's Encrypt issuers use **DNS-01**: cert-manager creates a TXT record `_acme-challenge.talos.hughboi.cc` in the **public** `hughboi.cc` zone at Cloudflare, Let's Encrypt checks it, and issues. That's the only way to get a wildcard, and nothing needs to be reachable from the internet.

### The Cloudflare token

Cloudflare dashboard → **My Profile → API Tokens → Create Token → Custom token**:

| Field | Value |
|---|---|
| Permissions | **Zone → DNS → Edit** and **Zone → Zone → Read** |
| Zone Resources | **Include → Specific zone → hughboi.cc** (nothing else) |
| Client IP filtering | Optional: your WAN IP |
| TTL | Optional; put a calendar reminder to rotate it |

Use a token for this cluster only, not the one production Traefik uses, so you can revoke one without breaking the other. Store it encrypted (chapter 8 shows the manual way):

```bash
apps/kubernetes/talos/secret.sh put platform cert-manager cloudflare-token-secret cloudflare-token
# -> apps/kubernetes/talos/platform/cloudflare-token-secret.sops.yaml (commit it)
```

### The wildcard certificate (`platform/traefik/wildcard-cert.yaml`)

```yaml
apiVersion: cert-manager.io/v1
kind: Certificate
metadata: {name: talos-wildcard, namespace: traefik}
spec:
  secretName: talos-wildcard-tls
  dnsNames: ["*.talos.hughboi.cc", "*.hughboi.cc"]
  issuerRef: {name: letsencrypt-production, kind: ClusterIssuer}
```

Test with **staging first** (Let's Encrypt production allows 5 duplicate certificates a week): set `issuerRef.name: letsencrypt-staging`, apply, wait for `READY True`, then switch to production.

*Verify:*

```bash
kubectl -n traefik get certificate talos-wildcard            # READY True
kubectl get certificaterequests,orders,challenges -A         # while it's issuing
openssl s_client -connect 10.10.30.71:443 -servername prometheus.talos.hughboi.cc </dev/null 2>/dev/null \
  | openssl x509 -noout -issuer -dates                        # issuer: Let's Encrypt
```

cert-manager renews 30 days before expiry. Alerts fire if a certificate is not ready for 10 minutes or expires within 14 days (chapter 10).

## 7.2 Traefik

```bash
helm repo add traefik https://traefik.github.io/charts && helm repo update traefik
helm install traefik traefik/traefik -n traefik --create-namespace --version 42.0.0 \
  -f apps/kubernetes/talos/platform/traefik/values.yaml --wait
```

`platform/traefik/values.yaml`:

| Setting | Why |
|---|---|
| `deployment.replicas: 3` + PDB `minAvailable: 1` | One per worker: ingress survives a worker reboot, and a drain never takes them all |
| `topologySpreadConstraints` with **`nodeTaintsPolicy: Honor`** | One replica per worker. Without `Honor`, the (tainted) control planes count as empty zones and the second replica never schedules |
| `ports.web` redirect → `websecure` | HTTP → HTTPS |
| `tlsStore.default.defaultCertificate: talos-wildcard-tls` | Every route with `tls: {}` gets the wildcard: no per-namespace certificate copies |
| `service.annotations lbipam.cilium.io/ips: 10.10.30.71` | Fixed LoadBalancer IP |
| `service.annotations external-dns.kubernetes.io/hostname: "*.talos.hughboi.cc"` | ExternalDNS publishes the wildcard record |
| `externalTrafficPolicy: Local` | Traefik sees the real client IP (the Gitea webhook route only accepts Athena, chapter 9). It needs a Traefik on whichever worker announces .71, hence one replica per worker |
| No `ingressClass`, CRD provider on | Routes are served without any class annotation. **Routes must not carry** `kubernetes.io/ingress.class: traefik-external` (k3s-era manifests did, and got 404s) |
| `--serversTransport.insecureSkipVerify=true` | Some backends (e.g. Proxmox-style UIs) use self-signed HTTPS |
| `global.sendAnonymousUsage: false`, `checkNewVersion: false` | No telemetry |
| `metrics.prometheus.serviceMonitor.enabled` | Request metrics in Prometheus |

A route (every app has one, `apps/<app>/ingressroute.yaml`):

```yaml
apiVersion: traefik.io/v1alpha1
kind: IngressRoute
metadata: {name: prometheus, namespace: monitoring}
spec:
  entryPoints: [websecure]
  routes:
    - match: Host(`prometheus.talos.hughboi.cc`)
      kind: Rule
      services:
        - name: kube-prometheus-stack-prometheus
          port: 9090
  tls: {}          # = the default certificate (the wildcard)
```

## 7.3 ExternalDNS

ExternalDNS watches Services (here: the Traefik Service's hostname annotation) and writes DNS records into BIND9 with signed dynamic updates. Records under `talos.hughboi.cc` only, so it can never touch production names.

The TSIG secret (same key BIND9 trusts, [2.2](02-Build-From-Code.md#22-what-must-exist-first)), stored encrypted:

```bash
apps/kubernetes/talos/secret.sh put platform external-dns bind9-tsig secret
```

```bash
helm repo add external-dns https://kubernetes-sigs.github.io/external-dns/ && helm repo update external-dns
helm install external-dns external-dns/external-dns -n external-dns --create-namespace \
  --version 1.23.0 -f apps/kubernetes/talos/platform/external-dns/values.yaml --wait
```

`platform/external-dns/values.yaml`:

| Setting | Why |
|---|---|
| `provider: rfc2136`, `--rfc2136-host=10.10.10.8`, zone `hughboi.cc`, key `tsig-key` / `hmac-sha256` | BIND9 dynamic updates, the same mechanism `scripts/dns-records.sh` uses for the other records (`opentofu/_sunset/bind9` is retired: `opentofu/_sunset/bind9`) |
| `domainFilters: [talos.hughboi.cc]` | Can't write outside the lab subdomain |
| `policy: sync`, `registry: txt`, `txtOwnerId: talos-lab`, `txtPrefix: extdns-` | Deletes records it no longer needs, but **only** records it created (TXT ownership markers) |
| `--rfc2136-axfr` | Reads the zone to see current records (BIND allows AXFR **only with the key**) |
| `--txt-wildcard-replacement=wildcard` | A TXT record can't be named `*`, so the marker for `*.talos` is `extdns-wildcard.talos` |
| `sources: [service]` | Watches Service annotations (`external-dns.kubernetes.io/hostname`); the old `external-dns.alpha.kubernetes.io/` prefix is ignored since 0.20 |

*Verify:*

```bash
dig +short @10.10.10.8 anything.talos.hughboi.cc     # 10.10.30.71
kubectl -n external-dns logs deploy/external-dns | tail -3   # "All records are already up to date"
```

## 7.4 Platform UIs

`platform/routes/ui-routes.yaml` (applied with the platform manifests):

| URL | Service |
|---|---|
| https://argo.hughboi.cc | Argo CD |
| https://prometheus.talos.hughboi.cc | Prometheus (Pocket ID login through oauth2-proxy) |
| https://longhorn.hughboi.cc | Longhorn UI (Pocket ID login through oauth2-proxy) |
| https://hubble.hughboi.cc | Hubble UI (Pocket ID login through oauth2-proxy) |
| https://headlamp.hughboi.cc | Headlamp, cluster UI (Pocket ID login through oauth2-proxy) |
| https://home.hughboi.cc | Homepage dashboard, behind the Pocket ID login (its route is in `apps/kubernetes/talos/apps/homepage/ingressroute.yaml`) |
| https://adguard.hughboi.cc | AdGuard web UI (Pocket ID login through oauth2-proxy; its route is in `apps/kubernetes/talos/apps/adguard/ingressroute.yaml`) |

Names (2026-12-16): the cluster's own tools and every app have one plain name, `<name>.hughboi.cc`, with a record in `network/dns/hughboi.cc.tsv` pointing at 10.10.30.71. `*.talos.hughboi.cc` is only for what also runs outside the cluster: its Prometheus (the central one is on the monitor VM) and its oauth2-proxy (`auth.talos`; the auth VM has `auth.hughboi.cc`). The default certificate covers both `*.hughboi.cc` and `*.talos.hughboi.cc`.

> [!NOTE]
> Prometheus, Longhorn, Hubble and Headlamp have no login of their own, so their routes carry the `sso` middleware (`platform/routes/sso.yaml`): Traefik forward-auth to **oauth2-proxy + Pocket ID**. Argo CD logs in with Pocket ID itself. Details: [chapter 15](15-SSO.md).

## 7.5 Until Let's Encrypt works: trust the lab CA

```bash
kubectl -n cert-manager get secret talos-lab-ca -o jsonpath='{.data.ca\.crt}' | base64 -d > talos-lab-ca.crt
sudo security add-trusted-cert -d -r trustRoot -k /Library/Keychains/System.keychain talos-lab-ca.crt
```

## Problems you may hit

| Symptom | Cause | Fix |
|---|---|---|
| Every route returns 404 | Routes carry an ingress-class annotation Traefik doesn't serve | Remove `kubernetes.io/ingress.class` from IngressRoutes |
| Second Traefik replica `Pending` | Topology spread counts tainted control planes | `nodeTaintsPolicy: Honor` |
| ExternalDNS ignores the Service | Old `external-dns.alpha.kubernetes.io/` annotation | `external-dns.kubernetes.io/hostname` |
| Certificate stuck, challenge "propagation check failed" | Checking against internal DNS (split-horizon) | `--dns01-recursive-nameservers-only` with public resolvers |
| Certificate stuck, `cloudflare-token-secret` not found | The token secret doesn't exist yet | 7.1 |
| Let's Encrypt `rateLimited` | Too many production attempts | Use `letsencrypt-staging` while testing |
| App returns 400 behind Traefik (Home Assistant) | App doesn't trust the proxy | Trust the pod network in the app (`trusted_proxies`) |

Next: [8 · Secrets](08-Secrets-SOPS.md)
