# 12. Operations (day 2)

Start every session with `source talos/lab/env.sh`.

## 12.1 Is everything OK?

```bash
kubectl get nodes                                        # 6 × Ready
kubectl get pods -A | grep -v -E 'Running|Completed'     # nothing (or only known-parked)
talosctl health --wait-timeout 2m                        # all checks OK
kubectl -n argocd get applications                       # Synced / Healthy (cilium: OutOfSync until synced by hand)
kubectl -n longhorn-system get volumes.longhorn.io \
  -o custom-columns=NAME:.metadata.name,STATE:.status.state,ROBUSTNESS:.status.robustness | grep -v healthy
```

Faster: `talos/lab/scripts/verify.sh` (every check in one run), the central Grafana → **Uptime** (everything reachable?) and Alertmanager (anything firing?).

Looking deeper at a node: read-only (`talos-ro`, [2.5](02-Build-From-Code.md#25-the-read-only-talosconfig)) unless you're changing something.

```bash
talos-ro dashboard -n 10.10.30.61                 # live CPU/memory/logs view
talos-ro -n 10.10.30.61 logs kubelet              # any service: etcd, containerd, apid, …
talos-ro -n 10.10.30.51 dmesg | tail              # kernel (OOM kills, disk errors)
talos-ro -n 10.10.30.51 get links,addresses,routes
talos-ro get members                              # cluster membership (discovery)
talosctl -n 10.10.30.51 get mc -o yaml            # admin only: the running machine config.
                                                  # It contains CA private keys: never paste it anywhere
```

## 12.2 Change a node's configuration

1. Edit `talos/lab/patches/*.yaml` or `talos/lab/nodes/<name>.yaml`; commit it.
2. Re-render: `talos/lab/scripts/gen.sh` (decrypts the secrets, writes and validates `talos/lab/rendered/<name>.yaml`).
3. Preview, then apply **one node first**:

   ```bash
   talosctl -n 10.10.30.61 apply-config -f talos/lab/rendered/w1.yaml --dry-run   # shows the diff
   talosctl -n 10.10.30.61 apply-config -f talos/lab/rendered/w1.yaml             # Talos reboots only if needed
   ```

4. Check it, then the rest, one at a time. Never all control planes at once.
5. Finish with OpenTofu so its state matches what the nodes run: the full flow, with `--mode=try` and one-node-at-a-time `tofu apply -target`, is [4.2](04-Changing-The-Cluster.md#42-change-a-machine-config-patch).

## 12.3 Reboot or shut down a node properly

```bash
talosctl -n 10.10.30.61 reboot --drain        # cordon + evict pods, then reboot
talosctl -n 10.10.30.51 reboot --drain        # control planes too (the VIP moves in ~1 s)
talosctl -n 10.10.30.61 shutdown              # cordons and drains by default
kubectl uncordon w1                           # after it's back, if it stayed cordoned

Always `--drain`, control planes included: some pods (cilium-operator) run on control planes.
Without the cordon, the scheduler keeps placing their replacements on the node that is shutting
down, and each is killed at once (2026-10-20: ~20 dead pod records in two minutes; harmless, clean
up with `kubectl -n kube-system delete pods --field-selector=status.phase=Failed`).
```

**One node at a time, and wait for Longhorn.** After a worker returns, its volume replicas resync.
Until this prints `0`, another worker holds the only up-to-date copy:

```bash
kubectl -n longhorn-system get volumes.longhorn.io -o json \
  | jq '[.items[] | select(.status.state=="attached" and .status.robustness!="healthy")] | length'
```

**The Proxmox hosts under the nodes** (patches, new kernel): never reboot a mini PC with its Talos VMs running. `talos/lab/scripts/host-update.sh --plan` shows what each host would get; without `--plan` it does pve-srv-4, 3, 2 in turn: cluster and Longhorn healthy, packages (`ansible/playbooks/proxmox/repos/`), and only for a new kernel: both nodes on that host shut down (cordon, drain), host reboot, nodes Ready and uncordoned, Longhorn healthy again before the next host. Stops at the first problem; ntfy on `homelab-provisioning`.

## 12.4 Upgrade Talos

Read the release notes first. One minor version at a time (1.14 → 1.15), and use the matching
`talosctl`.

1. If extensions change: edit `talos/proxmox/schematic.yaml`, get the new ID
   (`curl -sX POST --data-binary @talos/proxmox/schematic.yaml https://factory.talos.dev/schematics`).
2. Put the new installer image (`factory.talos.dev/metal-installer/<ID>:<version>`) in
   `talos/lab/patches/common.yaml`, and `SCHEMATIC`/`TALOS_VERSION` in `talos/lab/env.sh`. Commit.
3. Control planes first, then workers, **one node at a time**:

   ```bash
   talosctl -n 10.10.30.51 upgrade --image factory.talos.dev/metal-installer/<ID>:<version>
   # drains, installs, reboots, waits (defaults: --drain --wait)
   talosctl health --wait-timeout 10m          # before the next node
   ```

   Workers: also wait for Longhorn (12.3).
4. New VMs: OpenTofu downloads the matching ISO itself (`opentofu/talos/main.tf` reads the version and schematic from `talos/lab/env.sh`).

(`talos/lab/scripts/upgrade.sh` does steps 3 for every node, skipping nodes already upgraded.)

## 12.5 Upgrade Kubernetes

```bash
talosctl -n 10.10.30.51 upgrade-k8s --to <version> --dry-run   # shows what changes
talosctl -n 10.10.30.51 upgrade-k8s --to <version>             # rolls control plane, then kubelets
```

The version must be supported by the running Talos (see its release notes). Then update `kubectl`
on your laptop to the same minor.

## 12.6 Upgrade platform components and apps

| What | Where the version lives | How |
|---|---|---|
| Helm charts (Longhorn, Traefik, cert-manager, …) | `apps/kubernetes/talos/argocd/apps/<name>.yaml` `targetRevision` (only there: `deploy.sh` reads it) | Read the chart's changelog / upgrade notes; PR; Argo CD syncs |
| Cilium | `argocd/apps/cilium.yaml` (and `talos/lab/env.sh`) | PR, then **sync by hand** in Argo CD, during a quiet moment |
| App images | `image:` in `apps/<app>/*.yaml` | PR. Databases: dump first |
| Talos manifests (metrics-server, cert approver) | URLs in `talos/lab/patches/controlplane.yaml` | Re-render + apply to control planes |

Renovate opens these PRs (live since 2026-10-22, chapter 9.5).

## 12.7 Resize a node's VM

One node at a time. (The script that automated this, `resize-vm.sh`, was written for the first lab on one host and is retired: `talos/_sunset/lab-pve-srv-1/scripts/resize-vm.sh`.) The VMs belong to OpenTofu now, so the sizes live in `opentofu/talos/variables.tf` (`sizes`). By hand, on the node's own Proxmox host (the host column of `talos/lab/nodes.txt`; w1 = VM 904 on pve-srv-2):

1. Longhorn healthy (12.3 prints `0`).
2. Longhorn disk bigger (online, workers): on Proxmox `qm resize 904 scsi1 150G`. Talos grows the
   partition and filesystem on the next boot (`grow: true` in its `UserVolumeConfig`).
3. `talosctl -n 10.10.30.61 shutdown` (cordons, drains), wait until `qm status 904` = stopped.
4. On Proxmox: `qm set 904 --memory <MiB> --balloon 0 --cores <n>`, then `qm start 904`.
5. `kubectl get node w1 -w` until Ready; `kubectl uncordon w1`.
6. Wait for Longhorn healthy again (12.3) before the next node.
7. Record the new size in `opentofu/talos/variables.tf` (`sizes`, or `worker_memory_override` for one node), so the next `tofu plan` shows no change.

## 12.8 Add a worker

The cluster has three workers (w1-w3, one per host). A fourth:

1. Add a line to `talos/lab/nodes.txt` (name, role, IP, MAC, VM ID, Proxmox host): OpenTofu reads the node list from that file.
2. `talos/lab/nodes/w4.yaml`: copy `w1.yaml`, change the hostname, MAC and address.
3. `scripts/tofu.sh talos apply`, on Athena (`ssh -t athena 'cd ~/homelab && git pull --ff-only && scripts/tofu.sh talos apply'`), creates the VM with its static IP and applies its machine config ([opentofu/talos/README.md](../../opentofu/talos/README.md)).
4. It joins by itself. Longhorn finds its disk automatically; add its VLAN 40 address to the `talos` share's hosts in `storage/truenas/nfs-shares.tsv` and run `scripts/truenas-nfs.sh` (backups).
5. Longhorn stays at 2 replicas (`platform/longhorn/values.yaml`): with one worker per host, two copies already survive any one host.

## 12.9 etcd backups

> [!NOTE] **Paused 2026-11-30 to 2026-12-09.** The cause was not the full pool: since the move to VLAN 30 the nodes had no path to TrueNAS's storage network. They now have a NIC on VLAN 40 (`net1`), only Longhorn's pods may use it (`platform/network/storage-vlan-egress.yaml`), and the snapshots are encrypted (below).

etcd holds every Kubernetes object. A **CronJob takes a snapshot every night** at 08:30 UTC
(`platform/etcd-backup/`), encrypts it with age (sops, to the homelab and the Mac keys: neither
the cluster nor TrueNAS can read it) and writes it to TrueNAS:
`/mnt/The Archive/talos/etcd/etcd-<date>.db.sops`, 14 days kept. It uses a Talos credential that can only take snapshots (a `talos.dev`
ServiceAccount with role `os:etcd:backup`) and targets the API VIP (`-n 10.10.30.50`), so it
works whichever control plane is up. `BackupJobMissing` alerts if a day passes without a success.

```bash
kubectl -n kube-system create job etcd-backup-now --from=cronjob/etcd-backup   # run it now
kubectl -n kube-system logs job/etcd-backup-now -c store                      # where it went
sops decrypt --input-type binary --output-type binary etcd-<date>.db.sops > etcd-<date>.db   # on Athena or the Mac
talosctl -n 10.10.30.51 etcd snapshot talos/lab/backups/etcd-$(date +%F).db  # by hand, before risky changes
```

A snapshot contains every Secret, encrypted with the cluster's secretbox key (in
`talos/lab/secrets.sops.yaml`): treat it as sensitive. Restoring is in chapter 13.

**Fragmentation:** etcd's file grows and doesn't shrink after deletes (2026-10-20: 139 MB file,
47 MB in use). The `etcdDatabaseHighFragmentationRatio` alert says when to defragment, one member
at a time, leader last (`talosctl -n 10.10.30.51 etcd status` shows the leader):
`talosctl -n <ip> etcd defrag`.

## 12.10 Credentials that expire

| Credential | Check | Renew |
|---|---|---|
| `talosconfig` client certificate | `talosctl config info` | `talos/lab/scripts/credentials.sh` on the machine that holds it (Athena, the Mac): it takes the talosconfig from the OpenTofu state and a fresh kubeconfig from the cluster. On Athena also: Semaphore template `cluster-access` with `renew` true |
| `talosconfig-reader` (1 year) | `talosctl --talosconfig talos/lab/rendered/talosconfig-reader config info` | Delete it, re-run `scripts/bootstrap.sh` ([2.5](02-Build-From-Code.md#25-the-read-only-talosconfig)) |
| `kubeconfig` | its client certificate (`kubectl config view --raw`, decode `client-certificate-data`) | `talosctl -n 10.10.30.51 kubeconfig talos/lab/rendered/kubeconfig --force` |
| Cloudflare token | Cloudflare dashboard (TTL if set) | New token → `secret.sh put …` (chapter 7) |
| Gitea read token (Argo CD) | Gitea → Settings → Applications | New token → `secret.sh argocd-repo`, re-apply the bootstrap secret |
| Let's Encrypt wildcard | Alerts at 14 and 3 days | Automatic (cert-manager) |

## 12.11 Capacity

- Today: three workers of 20 GiB, one per mini PC, and control planes of 6 GiB (`opentofu/talos/variables.tf`). The numbers below are from the first lab (two 8 GiB workers at ~70–80% memory with three apps parked). **Kubernetes needs a spare node's worth of
  headroom (N+1):** draining one of two workers moves everything onto the other. At ~75% that
  pushed the survivor to 98% CPU and probe timeouts; at 85% the kernel OOM-killer took a node
  down.
- **Kubernetes never rebalances on its own**: pods are placed once, at creation. The **descheduler**
  (CronJob every 15 min, `platform/descheduler/values.yaml`) evicts pods from busy nodes based on
  real usage (metrics-server), at most 5 per node per run, respecting PDBs.
- Each mini PC has 30 GiB and gives 26 GiB to its two Talos VMs ([opentofu/talos/README.md](../../opentofu/talos/README.md)), so there is little room to grow a VM without more RAM in the host.
- Free memory now: park apps (chapter 11). The third worker and the 3-host build are done (2026-11-07).

## 12.12 Stress and chaos testing

`talos/stress/talos-stress.sh` (any Talos cluster; see its README) measures API latency,
scheduling, churn and network, and with `chaos` reboots/crashes workers and control planes while
measuring app and API availability. Re-run it after big changes; results from the first run are in
`talos/README.md`.

## Roadmap

In rough priority order. Each becomes a PR that updates this runbook.

| # | Item | Why |
|---|---|---|
| 1 | **Done** (2026-10-21/22): Argo CD live, Renovate, CI on every PR | Real GitOps: every change via PR, reviewed and linted |
| 2 | **In git** (token, production issuer, receivers): Cloudflare token → Let's Encrypt; Discord + healthchecks.io receivers | Trusted TLS; second alert path + dead man's switch |
| 3 | **Done** (chapter 15): forward-auth (oauth2-proxy + Pocket ID) for Longhorn, Hubble, Prometheus, Headlamp; Pocket ID SSO for Grafana and Argo CD | Those UIs had no login |
| 4 | **Done** (chapter 11.3): NetworkPolicies: default-deny ingress per app namespace + explicit allows | Lateral movement between apps |
| 5 | Kyverno in Audit mode (require limits/probes, no `:latest`, restricted security context), then Enforce | Guard rails on everything Argo CD applies |
| 6 | Runtime + supply-chain security: Tetragon (Cilium eBPF), Trivy Operator; replaces Wazuh/CrowdSec for the cluster | Kubernetes-native detection and scanning |
| 7 | etcd restore drill (metrics and nightly snapshots to TrueNAS: done) | DR for the control plane |
| 8 | Second BIND9 (Le Potato), S3 backup target, Vaultwarden standby | Remove single points of failure |
| 9 | Network: host on a 2.5G switch port, consistent MTU on VLAN 10 (Cilium native routing + eBPF masquerade: done) | Throughput; see the Network-Map |
| 10 | API endpoint: DNS name + external L4 load balancer instead of only the L2 VIP | ~60–90 s API gap on a control-plane crash |
| 11 | **Done** (2026-11-07, `opentofu/talos`): OpenTofu (`bpg/proxmox` + `siderolabs/talos`) | A full rebuild becomes one `tofu apply` |
| 12 | Optional: Cilium BGP with the UXG, Arc A380 GPU worker for Jellyfin/Immich | Learning; media on the cluster |

Next: [13 · Disaster recovery](13-Rebuild-DR.md)
