---
tags: [area/talos, type/runbook]
---

# 13. Disaster recovery and rebuild

What you need to rebuild, where it lives, and the order to do it in. Practice the drills: a rebuild you've never done takes far longer than the one you have.

## 13.1 What exists where

| Thing | Lives in | Survives losing the cluster? | Survives losing `pve-srv-1`? |
|---|---|---|---|
| All configuration (Talos patches, Helm values, manifests, Argo CD apps) | git: Gitea on Athena + the private GitHub copy (`itshughboi/homelab-mirror`) + every clone | ✅ | ✅ (the private GitHub copy, laptop clone) |
| Secrets (encrypted) | git (`*.sops.yaml`) | ✅ | ✅ |
| **age private keys** (decrypt every secret) | Mac, Athena, **Vaultwarden** | ✅ | ⚠️ Mac + Vaultwarden export only |
| App data (Longhorn volumes) | 2 replicas on the workers (mini PCs) + nightly backups on TrueNAS NFS (chapter 6) + the daily PBS backup of the Talos VMs | ✅ | ⚠️ the replicas, yes (the workers are on pve-srv-2/3/4); every backup, no: **TrueNAS and PBS are VMs on pve-srv-1** |
| etcd snapshots | Nightly to TrueNAS `/mnt/The Archive/talos/etcd/` (14 days, age-encrypted, chapter 12.9), plus manual ones in `talos/lab/backups/` | ✅ | ❌ TrueNAS is on pve-srv-1 (manual copies on the laptop survive) |
| Tokens (Cloudflare, Gitea, Discord, healthchecks) | Encrypted in git; re-creatable in each service | ✅ | ✅ |
| VM-level backups | PBS (a VM on `pve-srv-1`): all six Talos VMs daily, datastore `zfs-backups`, namespace `talos` (`proxmox/backup-jobs.json`, job `talos-nodes`) | ✅ | ❌ |

> [!CAUTION] **Today every backup of the app data lives on one physical host, pve-srv-1.** The live replicas are on the mini PCs (pve-srv-2/3/4), but the Longhorn and etcd backups go to TrueNAS (a VM on pve-srv-1) and PBS is a VM on it too. There is no off-site copy yet, and only the etcd snapshots are encrypted. One dead power supply or motherboard there and the backups depend on the passed-through disks being readable elsewhere. The fix is an **off-site copy** (3-2-1: 3 copies, 2 media, 1 off-site): Longhorn's second backup target as S3 on an off-site provider (Backblaze B2, Wasabi, Hetzner Storage Box), and/or a PBS sync to a second location (the Synology, once it is off-site). Top of the DR roadmap.

**The one thing you can't recreate: the age private keys.** Without one of them, no secret in the repo decrypts. Keep the Vaultwarden copy current and make sure Vaultwarden itself is backed up off-host.

## 13.2 Scenarios

### A worker dies

Pods on it are evicted after ~5 minutes (the default `not-ready` toleration) and start on another worker (Longhorn's `nodeDownPodDeletionPolicy` force-deletes the stuck pods so their volumes can move); their Longhorn volumes are **Degraded** (one replica left) but work. Services stop sending traffic to it after ~40–50 s.

Replace it from `opentofu/talos`: replace both the VM and its config apply ([4.3](04-Changing-The-Cluster.md#43-add-move-or-replace-a-node) has the command), so the new VM gets the **same MAC and static IP** (from `talos/lab/nodes.txt`) and its machine config. It rejoins as `w1`. In the Longhorn UI, remove the old node's disk if it's gone; replicas rebuild onto the new disk. Wait for all volumes `healthy`.

### A control plane dies

etcd keeps quorum (2 of 3). The API VIP moves to another control plane (up to ~90 s after a crash). Replace the node:

```bash
talosctl -n 10.10.30.51 etcd members                    # find the dead member's ID
talosctl -n 10.10.30.51 etcd remove-member <member-id>  # forget it
# recreate the VM (same MAC) and apply its config: tofu apply -replace for both resources (4.3)
talosctl -n 10.10.30.51 etcd members                    # 3 again
```

### etcd quorum lost (two or three control planes gone)

Drilled on 2026-12-19: that morning's snapshot, checked against its SHA-256, decrypted on the Mac into a container's memory and restored with `etcdutl`. etcd came up healthy with the same deployments (64), namespaces (33), secrets (77) and volumes (27) as the running cluster; the secrets inside are stored encrypted. Not drilled: putting it back into Talos.

The API is down; running pods keep running but nothing can change. Recover from the latest snapshot (the `etcd/` folder of the TrueNAS share `talos`, copy it to your laptop; [12.9](12-Operations.md#129-etcd-backups)):

1. Get all control planes into maintenance mode or freshly installed with their configs (to recreate a VM from OpenTofu, [4.3](04-Changing-The-Cluster.md#43-add-move-or-replace-a-node)), **without** running `bootstrap`: read the plan and make sure it doesn't include `talos_machine_bootstrap.this`.
2. Decrypt it on Athena or the Mac (the snapshots are age-encrypted since 2026-12-09): `sops decrypt --input-type binary --output-type binary etcd-<date>.db.sops > etcd-<date>.db`.
3. On one control plane: `talosctl -n 10.10.30.51 bootstrap --recover-from=./etcd-<date>.db`.
4. The others join. Check with `talosctl -n 10.10.30.51 etcd members` and `kubectl get nodes`.

Everything changed after the snapshot is lost from etcd (not from Longhorn volumes). Follow the Talos docs' *Disaster Recovery* page for your version alongside this.

### One app's data is corrupted or deleted

Restore its volume from the nightly backup: [6.6](06-Storage-Longhorn.md#66-restoring-a-real-apps-volume). The backups missed 2026-11-30 to 2026-12-08 (the nodes had no path to TrueNAS then); that week is only inside the PBS backups of the worker VMs.

### The whole cluster is gone (the host is fine)

The fast, declarative path: OpenTofu for the VMs and Talos, scripts for Cilium and Argo CD, git for everything else. Each step is explained in [2 · Build from code](02-Build-From-Code.md) (steps 1 to 3) and [3 · Bootstrap GitOps](03-Bootstrap-GitOps.md) (steps 4 to 7); the table is the order and the timing.

| Step | What | Time (2026-11-07 run) |
|---|---|---|
| 1 | Tools + your age key; Athena up (it holds the OpenTofu state: `scripts/tofu.sh talos` plans without errors) | 2 min |
| 2 | `tofu destroy -target=proxmox_virtual_environment_vm.node` (if old VMs exist): 14 resources, never `talos_machine_secrets` | 1 min |
| 3 | `tofu plan` (15 to add, 0 change) then `tofu apply`: 6 VMs, Talos installed, configs applied, etcd bootstrapped | ~10 min |
| 4 | `talos/lab/scripts/bootstrap.sh`: kubeconfig, Cilium, LB pool, `talosctl health` | ~5 min |
| 5 | **Data to keep?** Longhorn by hand first, backup target set, **restore every volume** (below), *before* step 6 | 15–30 min |
| 6 | `source talos/lab/env.sh`, then `apps/kubernetes/talos/deploy.sh`: Argo CD + KSOPS + root app; Argo syncs the rest | ~12 min to all green |
| 7 | `talos/lab/scripts/verify.sh`: ALL CHECKS PASSED; central uptime checks 23/23 | 1 min |

**2026-11-07, first full rebuild (move to three hosts, cp3 + w3 onto pve-srv-4):** destroy at ~16:15, `verify.sh` all green at ~16:50, so **about 35 minutes** from destroy to every app serving. Step 5 was skipped on purpose: the Longhorn data was disposable (one faulted volume, ezbookkeeping; the real data lives on Docker), so every PVC started empty.

Lessons from that run:

- **`source talos/lab/env.sh` in your own shell before `deploy.sh`.** `bootstrap.sh` sources it in its own process only; afterwards `kubectl` falls back to `~/.kube/config` (another cluster). `deploy.sh` refuses to run without the Talos cluster, which caught it.
- **Right after `deploy.sh`, `verify.sh` fails ~19 checks** (pods `ContainerCreating`, apps 503): fresh nodes pull every image. Wait ~10 minutes, run it again.
- **`cilium` shows OutOfSync** after a rebuild: `bootstrap.sh` installs it with Helm, so its resources lack Argo CD's tracking annotation. It's on manual sync by design; check *App Diff* in the UI (only tracking metadata) before syncing it.
- **Delete `argocd-initial-admin-secret`** once SSO login works.
- **Athena is the bastion for the cluster** (decided 2026-12-14): it holds the talosconfig and the kubeconfig next to the age key and the OpenTofu state they come from, and has the same tools as the Mac (`ansible/playbooks/ubuntu/cluster-access`, Semaphore template `cluster-access`). Cluster work runs there, on the lab's network: `ssh -t athena 'cd ~/homelab && source talos/lab/env.sh && apps/kubernetes/talos/deploy.sh'`. A rebuild needs the laptop only to start it. What that makes of Athena: [Secrets-Inventory](../5-security/Secrets-Inventory.md).

Because the cluster secrets come from git, the new cluster has the **same CAs**: existing talosconfig/kubeconfig keep working, and Kubernetes Secrets restored from etcd snapshots stay readable.

**Why Longhorn before Argo CD (step 5):** if Argo CD creates the apps first, each PVC gets a new, empty volume. Restore first: Longhorn UI → **Backup** → select the volumes → *Restore Latest Backup*, tick **Use Previous Name**, then on each restored volume *Create PV/PVC* with **Use Previous PVC** (namespace and PVC name come from the backup). When Argo CD later applies the app, its PVC already exists and is bound to the restored data.

Let's Encrypt allows 5 identical certificates a week: for rebuild **drills**, point the wildcard at `letsencrypt-staging`.

### pve-srv-1 is gone

Every server VM is gone with it: Athena (BIND, Gitea, Semaphore), edge (the proxy for every name), auth (sign-in, the vault), monitor (central monitoring, ntfy), dock-prod, TrueNAS and PBS. The Talos VMs are on the mini PCs and keep running, but without DNS (the nodes resolve through BIND9 on Athena), git and every backup. Order: Proxmox on new hardware → (if the passed-through disks survived) TrueNAS/PBS VMs re-attach their disks → Athena from PBS (DNS, Gitea) → then the cluster rebuild above, if the cluster needs one. Without the disks, only an off-site copy helps: see the caution in 13.1.

## 13.3 Drills

| Drill | How | How often |
|---|---|---|
| Restore one volume from backup | `apps/kubernetes/talos/restore-drill.sh` (or 6.5 by hand) | Monthly, and after storage/NAS changes |
| Restore a real app | 6.6 on a copy (different namespace) | Quarterly |
| etcd snapshot + restore | Snapshot, then restore into a throwaway cluster | Twice a year |
| Full rebuild | 13.2 "whole cluster", on the lab | Yearly, or before big changes |

Last results: volume restore drill **PASS** 2026-10-20 (64 MiB: backup 14 s, restore 77 s). Full rebuild **PASS** 2026-11-07 (empty volumes, about 35 minutes destroy to all green; 13.2).

Next: [14 · Troubleshooting](14-Troubleshooting.md)
