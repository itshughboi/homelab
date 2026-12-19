---
tags: [area/talos, type/readme]
---

# talos-stress

Stress and chaos test for **any** Talos Linux Kubernetes cluster. Nothing here is tied to the lab: nodes, roles and IPs are discovered from Kubernetes, and the tool talks to whatever cluster your `KUBECONFIG` / `TALOSCONFIG` (or the `--kubeconfig` / `--talosconfig` / `--*-context` flags) point at.

Requires bash 5 (`brew install bash` on macOS), `kubectl`, `talosctl` and `jq`.

```bash
./talos-stress.sh                     # safe tests: no node is disrupted
./talos-stress.sh chaos               # reboots / crashes nodes (asks you to type the context name)
./talos-stress.sh api network         # pick individual tests
./talos-stress.sh --help
```

A markdown report is written to `./stress-reports/` (gitignored). The exit code is non-zero if any test failed, so it can gate a pipeline.

## What it tests

| Test | What happens | Pass criteria |
|---|---|---|
| `api` | 30 timed `/readyz` calls, then 200 ConfigMaps created by 20 parallel clients, listed, deleted | all objects created, no errors |
| `schedule` | pause Deployment scaled to 10 pods per worker, then to 0 | all Running within 600s |
| `churn` | 3 rolling restarts of that Deployment | every rollout completes, nothing stuck |
| `network` | Service via cluster DNS ×20; one pod pinned to **every** node and curled; internet egress | 20/20 and every node reachable (egress is informational) |
| `resources` | stress-ng burns 80% CPU + fills 60% memory on every worker | API and canary ≥ 99% available, no NotReady nodes |
| `worker-reboot` | `talosctl reboot --drain` on one worker (planned maintenance) | node back, cluster healthy; app should see **no** downtime |
| `worker-crash` | worker lost without drain | node back, cluster healthy (downtime numbers are the finding) |
| `cp-reboot` | graceful reboot of the control plane holding the API endpoint/VIP | node back, etcd intact, cluster healthy |
| `cp-crash` | that control plane lost without warning | same |

While tests run, two monitors record availability:

- **API probe**: `kubectl get --raw /readyz` every 0.5s from your machine against the kubeconfig's server (VIP / load balancer). This is what humans and CI see.
- **Canary app**: an nginx Deployment spread across nodes (with a PodDisruptionBudget), plus a probe pod curling its Service every 0.5s. This is what users of an app in the cluster see.

Chaos tests refuse to run unless every node is Ready and etcd has one member per control plane. Control-plane tests require at least 3 control planes, and worker tests at least 2 workers (override with `--force`). After each chaos test the tool waits for full recovery (`talosctl health`) before the next one.

## Crash realism: power hooks

Without hooks, `*-crash` uses `talosctl reboot --mode force` (no drain, no graceful service shutdown). For a real power cut, pass commands for your platform. `{name}`, `{ip}` and `{vmid}` are substituted:

```bash
# Proxmox
./talos-stress.sh worker-crash cp-crash \
  --power-off-cmd 'ssh -n root@pve qm stop {vmid} --skiplock' \
  --power-on-cmd  'ssh -n root@pve qm start {vmid}' \
  --vmid-map cp1=801,cp2=802,cp3=803,w1=804,w2=805

# Bare metal over IPMI
--power-off-cmd 'ipmitool -I lanplus -H {name}-bmc.example.com -U admin -E chassis power off' \
--power-on-cmd  'ipmitool -I lanplus -H {name}-bmc.example.com -U admin -E chassis power on'
```

The node stays off for `--power-hold` seconds (default 60). If the script is interrupted, cleanup powers it back on, uncordons nodes and deletes the scratch namespace.

## Options worth knowing

| Flag | Default | Purpose |
|---|---|---|
| `--target NODE` | auto | node for chaos tests (auto: VIP holder for CP tests; a worker running a canary pod, not the probe, for worker tests) |
| `--replicas-per-node N` | 10 | schedule density |
| `--stress-duration S` / `--stress-cpu PCT` / `--stress-mem PCT` | 120 / 80 / 60 | resources test load |
| `--namespace` | `talos-stress` | scratch namespace (PSA `restricted`, deleted afterwards unless `--keep`) |
| `--yes` | off | skip the confirmation (scripted runs) |

Air-gapped or private registry: override `IMG_PAUSE`, `IMG_WEB`, `IMG_CURL`, `IMG_STRESS` env vars.

## Reading the results

- **API outage on `cp-crash`** is set by your API endpoint design. A Talos Layer2 VIP has to wait for the dead holder's etcd lease to expire (about 60–90s in this lab). An external load balancer health-checking all API servers usually shows only a few seconds.
- **Canary outage on `worker-crash`** shows how long Services kept sending traffic to pods on the dead node: roughly the node-monitor grace period (~40–50s). Graceful `worker-reboot` should be 100%. If it isn't, check PDBs, replica spread and readiness probes.
- **"pods still bound after Ns down"**: pods on a dead node aren't rescheduled until the default 300s `not-ready`/`unreachable` toleration expires. Stateless apps that must fail over faster can set lower `tolerationSeconds`.
- **API dips during `resources`** while control planes are idle point to contention on the **hypervisor** (CPU steal), not Kubernetes. That's typical when all nodes share one host.
