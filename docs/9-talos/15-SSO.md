---
tags: [area/talos, type/guide]
reviewed: 2026-12-18
---

# 15 · Single sign-on (Pocket ID)

Every web UI on the Talos cluster logs in with **Pocket ID** (`https://pocket.hughboi.cc`, running on Docker). It uses passkeys, so there's no password to remember. Membership of the Pocket ID group **admin** is what grants access.

| UI | How it logs in | What `admin` gets you |
|---|---|---|
| Argo CD | Built-in OIDC: **Log in via Pocket ID** | `role:admin` |
| Grafana | Built-in OAuth: **Sign in with Pocket ID** | Grafana server admin + org Admin (others: Viewer) |
| Prometheus, Longhorn, Hubble, Headlamp | No login of their own: **oauth2-proxy** sends you to Pocket ID first | Access. Headlamp then signs in to the Kubernetes API with Pocket ID too (below) |

One login covers all of the oauth2-proxy group: it sets a cookie (`_talos_oauth2_proxy`) for `.hughboi.cc`, valid 7 days (then you log in again; the cookie is kept minimal, without Pocket ID's tokens). The protected tools are on plain names (longhorn, hubble, headlamp, adguard.hughboi.cc) since 2026-12-16; the auth VM's oauth2-proxy uses its own cookie name for the same domain. Sign out: `https://auth.talos.hughboi.cc/oauth2/sign_out`.

## How it fits together

```
browser ──► Traefik ──► longhorn.hughboi.cc
               │  "sso" middleware: ask oauth2-proxy first (forwardAuth)
               ▼
           oauth2-proxy ── logged in? ──yes──► 202, Traefik passes the request on
               │ no
               ▼
           Pocket ID login (passkey) ──► https://auth.talos.hughboi.cc/oauth2/callback
               └─► cookie for .hughboi.cc, back to Longhorn
```

Files:

- `platform/argocd/values.yaml`: `oidc.config` + `rbac` (`g, admin, role:admin`)
- `platform/monitoring/values.yaml`: Grafana `auth.generic_oauth` + `envFromSecret: grafana-oidc`
- `platform/oauth2-proxy/values.yaml` + `argocd/apps/oauth2-proxy.yaml`: the login gate
- `platform/routes/sso.yaml`: `auth.talos.hughboi.cc` and the `sso` middleware (one per namespace; Traefik doesn't allow cross-namespace references here). `ui-routes.yaml` adds it to the routes.
- Secrets (SOPS, platform/): `argocd-oidc`, `grafana-oidc`, `oauth2-proxy`

The local `admin` logins of Argo CD and Grafana stay as **break-glass** for when Pocket ID is down.

## Creating the clients

`apps/kubernetes/talos/sso-clients.sh` does it all: it creates the three Pocket ID clients via the API, limits each to the `admin` group, and writes each secret straight into its SOPS file. Nothing is printed. It needs a Pocket ID API key (Pocket ID → Settings → API Keys) in the keychain: `security add-generic-password -s pocket-id-api -a admin -w` (it asks for the key twice). Then commit the three `.sops.yaml` files. `--rotate` gives existing clients new secrets.

By hand, without the script: Pocket ID → **Administration → OIDC Clients → Add**:

| Name | Callback URL | PKCE | Then |
|---|---|---|---|
| Talos Argo CD | `https://argo.hughboi.cc/auth/callback` | off (Argo CD's web login doesn't send it) | |
| Talos oauth2-proxy | `https://auth.talos.hughboi.cc/oauth2/callback` | on | |

For each: **Allowed user groups → admin**, save, copy the client ID and secret, and put them in the Secret with `apps/kubernetes/talos/secret.sh put platform <namespace> <name> <keys...>`:

- `secret.sh put platform argocd argocd-oidc client-id client-secret`, then add the label `app.kubernetes.io/part-of: argocd` (`secret.sh edit platform/argocd-oidc.sops.yaml`). Argo CD only reads `$secret:key` references from Secrets carrying that label.
- `secret.sh put platform monitoring grafana-oidc GF_AUTH_GENERIC_OAUTH_CLIENT_ID GF_AUTH_GENERIC_OAUTH_CLIENT_SECRET`
- `secret.sh put platform oauth2-proxy oauth2-proxy client-id client-secret cookie-secret`. For the cookie secret, generate 32 random bytes: `python3 -c 'import base64,os;print(base64.urlsafe_b64encode(os.urandom(32)).decode())'`

## Adding SSO to another UI

- **It supports OIDC itself** (most apps do): create a Pocket ID client for it (callback URL from the app's docs), allowed group `admin`, secret into SOPS, OIDC settings in its values/config.
- **It doesn't:** add the `sso` middleware to its IngressRoute. If the app is in a namespace that has no `sso` Middleware yet, add one to `routes/sso.yaml` (copy one, change the namespace).

## Kubernetes API and Headlamp

The Kubernetes API server trusts Pocket ID logins, the way a company's cluster trusts Entra ID or Okta: Headlamp's **Sign in** and `kubectl` (through kubelogin) both get a Pocket ID token, the API server checks it, and RBAC decides what you may do. Nobody makes tokens by hand any more.

- **The trust:** `talos/lab/patches/controlplane.yaml` (`KubeAuthenticationConfig`: Pocket ID as issuer, the two clients below as audiences, the claims). Users arrive as `pocket:<username>`, groups as `pocket:<group>`.
- **The rights:** `apps/kubernetes/talos/platform/headlamp/oidc-admins.yaml`: the Pocket ID group `admin` is cluster-admin. Narrower roles for other groups go next to it.
- **The clients:** "Talos Headlamp" (confidential, its secret in `platform/headlamp-oidc.sops.yaml`) and "Talos kubectl" (public with PKCE, so no secret on the Mac), both only for the group `admin`. `apps/kubernetes/talos/platform/headlamp/pocket-client.sh` makes them through the Pocket ID API (the key from `ansible/playbooks/proxmox/baseline-secrets.sops.yaml`), writes their IDs into the Talos patch and Headlamp's secret into SOPS. `ROTATE=1` makes a new Headlamp secret.
- **kubectl:** `brew install int128/kubelogin/kubelogin` (in the dotfiles infra Brewfile; Homebrew's own `kubelogin` is Azure's, a different tool), then `talos/lab/scripts/kubelogin.sh` adds the context `pocket` to the kubeconfig. `kubectl --context pocket get nodes` opens the browser the first time each day and renews quietly after that. Run the script again after `credentials.sh`, which rewrites the kubeconfig.
- **Break-glass:** the admin certificate (the kubeconfig `talos/lab/scripts/credentials.sh` writes, the default context) doesn't depend on Pocket ID, and Headlamp still takes a token: `kubectl -n headlamp create token headlamp-admin --duration=24h`.

Setting it up (once):

1. On a branch, run `apps/kubernetes/talos/platform/headlamp/pocket-client.sh`, commit what it changed, open the PR and merge. Argo CD gives Headlamp its Sign in button and the `pocket:admin` binding.
2. Apply the Talos patch the usual way ([4.2](04-Changing-The-Cluster.md#42-change-a-machine-config-patch)): `gen.sh`, a dry run on cp1, then the control planes one at a time. Each restarts its API server; the others keep the cluster answering.
3. Check: `talos/lab/scripts/kubelogin.sh`, then `kubectl --context pocket auth whoami` shows `pocket:Hughboi` in `pocket:admin`. In Headlamp, **Sign in** goes through Pocket ID.

## Troubleshooting

| Symptom | Cause | Fix |
|---|---|---|
| Pocket ID: "You're not allowed to access this service" | Your user isn't in the client's allowed group | Pocket ID → Users → you → groups: `admin` |
| Argo CD: "failed to get token: invalid_grant" / PKCE error | PKCE turned on for the Argo CD client | Turn PKCE off on "Talos Argo CD" |
| Grafana logs you in as Viewer | No `groups` in the token | Pocket ID client scopes include `groups`; you're in `admin` |
| Longhorn etc. answer 500 / redirect loop | oauth2-proxy down or its secret missing | `kubectl -n oauth2-proxy logs deploy/oauth2-proxy`; break-glass: `kubectl -n longhorn-system port-forward svc/longhorn-frontend 8080:80` |
| Everything needs a login again after a week | Cookie expiry (`cookie_expire = 168h`) | Expected |
| 500 on `auth.talos.hughboi.cc/oauth2/callback`, log: "email in id_token … isn't verified" | oauth2-proxy refuses unverified emails by default | `insecure_oidc_allow_unverified_email = true` (access is by group, not email). Fixed 2026-10-21 |
| 500 on the callback, log: "Invalid code verifier"; login loops | Parallel login attempts sharing one CSRF cookie | `cookie_csrf_per_request = true`. Fixed 2026-10-21. Clear the site's cookies once if it still loops |
| Any `*.talos.hughboi.cc` site: **431 Request Header Fields Too Large** | Too many/too big oauth2-proxy cookies (they're sent to every `*.talos` site): leftovers from a login loop, or a session cookie carrying Pocket ID's tokens | Clear the cookies for `talos.hughboi.cc`. Prevented by `session_cookie_minimal = true` and `cookie_csrf_expire = "2m"` (2026-10-21) |
| Headlamp or kubectl --context pocket: "Unauthorized" | The API server doesn't have the Pocket ID settings yet, or the token's audience isn't the client ID in the patch | `talosctl -n 10.10.30.51 get kubeapiserverconfigs` / the patch's `oidc-client-id` vs `pocket-client.sh`; the admin kubeconfig still works meanwhile |
| kubectl --context pocket: "Forbidden" | Signed in, but not in the Pocket ID group `admin` | Pocket ID → Users → you → groups |

Back to the [overview](index.md).
