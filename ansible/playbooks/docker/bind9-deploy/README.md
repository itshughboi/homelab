---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# bind9-deploy

Deploys BIND9 on Athena from git: the config files (`named.conf`, `named.conf.local`, `named.conf.options`) and the image/flags in `apps/docker/bind9/compose.yaml`. BIND9 is the DNS for everything (and has no secrets in an `.env`, so `sops-deploy` doesn't apply), so this playbook tests every change before it reaches the live server and undoes it if the live server then fails a check.

| Step | What | On failure |
|---|---|---|
| 1. Pull + drift guard | Pull `main`; compare the live files with the commit they were deployed from (`/home/hughboi/bind9/DEPLOYED_REV`) | Stops: someone edited the host. Put that change in git first |
| 2. Baseline | The running server answers: zone (authoritative), recursion, DNSSEC | Stops: don't deploy onto a broken server |
| 3. Sandbox | The new image + the repo's files + a copy of the live zones, on port 5300: `named-checkconf -z`, the same checks plus "AXFR refused without TSIG", and the exporter (compose.yaml's flags) reading the sandbox's statistics | Stops, sandbox removed, nothing changed |
| 4. Switch | Back up the files and the old `compose.yaml`; install the new files; recreate the container if the image/flags changed, otherwise `rndc reconfig` (no downtime); recreate the Unbound sidecar if `unbound.conf` changed (its hash is a label) | Rollback |
| 5. Verify | The Unbound sidecar answers over DoT; zone checks again; outside lookups reach Quad9 as DoT (`proto.on.quad9.net`); same zone records as before (journal replayed); TSIG update add/delete works; unsigned update refused; exporter `bind_up 1`; then records the deployed commit | Rollback: previous files + image (and no sidecar if it didn't have one), checked to serve again, run marked failed |

Zone files are **not** deployed: the zones are dynamic (`scripts/dns-records.sh` and ExternalDNS update them with TSIG; the Terraform BIND code is retired), so the live data is the zone file + journal on Athena. `config/zones/` in the repo is only the seed for a new server.

## Run it

```sh
cd ansible
# Rehearsal: steps 1-3 only, changes nothing on the live server
ansible-playbook playbooks/docker/bind9-deploy/main.yaml -l athena -e preflight_only=true
# Deploy
ansible-playbook playbooks/docker/bind9-deploy/main.yaml -l athena
```

**Semaphore:** the Task Template `bind9-deploy` (`ansible/semaphore/templates.json`: this playbook, the shared inventory, `--limit athena`). The pipeline starts it after a merge that changes `apps/docker/bind9/` (`scripts/deploy-on-merge.sh`); by hand: `scripts/semaphore-run.sh bind9-deploy`. Optionally a second template with the extra variable `preflight_only: true` for rehearsals.

**History:** the first 9.20 deploy (2026-10-20) passed every DNS check live, then the exporter reported `bind_up 0`: 9.20 removed the `tasks` statistics group the exporter asked for. The playbook rolled back to 9.18 by itself (healthy again within seconds). Since then the rehearsal also runs the exporter against the sandbox, which catches this before the switch.

**First run on a host without `DEPLOYED_REV`:** the playbook assumes the live files came from the checkout's commit before the pull. If that's not true, say which commit they came from: `-e deployed_rev=<sha>`. (2026-10-20: Athena's config is from `4a8b41d`, PR #77; the first deploy rolls out PR #81, BIND 9.20.)

## Manual equivalent

If Semaphore and Ansible are unavailable, the same steps by hand on Athena: test the new image on a copy of the config on port 5300 ([bind9 README](../../../../apps/docker/bind9/README.md#image-2026-10-20-bind-920)), back up `/home/hughboi/bind9/config/named.conf*`, copy the repo's files there, `docker compose up -d bind9` (image changed) or `docker exec bind9 rndc reconfig` (config only), then check with `dig @10.10.10.8 hughboi.cc SOA`, `dig @10.10.10.8 cloudflare.com`, `dig +dnssec @10.10.10.8 isc.org` (`ad` flag) and `dig @10.10.10.8 hughboi.cc AXFR` (must fail).
