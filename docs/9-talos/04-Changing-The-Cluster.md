# 4. Changing the cluster

Goal: change the running cluster the same way it was built, from the files in git. The flow is always: branch, edit, PR (CI runs `tofu fmt -check` and `tofu validate` on `opentofu/`, and yamllint on `talos/`), merge, then apply from your Mac on an up-to-date `main`. Nothing applies Talos or OpenTofu changes automatically: Argo CD only handles what is in `apps/kubernetes/talos/` (and the Cilium values).

Before any change, on your Mac:

```bash
git switch main
```

```bash
git pull
```

```bash
source talos/lab/env.sh
```

The OpenTofu state is always current: it lives in Postgres on Athena, and `scripts/tofu.sh talos` connects to it ([2.3](02-Build-From-Code.md#23-build), step 2).

## 4.1 Where each kind of change lives

| Change | Edit | Applied by |
|---|---|---|
| Machine config for every node, one role, or one node | `talos/lab/patches/common.yaml`, `controlplane.yaml`, `worker.yaml`, `talos/lab/nodes/<name>.yaml` | OpenTofu, after a preview with `talosctl` (4.2) |
| Add, move or replace a node | `talos/lab/nodes.txt` and `talos/lab/nodes/<name>.yaml` | OpenTofu (4.3) |
| VM size | `opentofu/talos/variables.tf` (`sizes`, `worker_memory_override`) | By hand one node at a time, then recorded in the file ([12.7](12-Operations.md#127-resize-a-nodes-vm)) |
| Talos version or extensions | `talos/lab/env.sh` (`TALOS_VERSION`, `SCHEMATIC`), the installer image in `patches/common.yaml`, `talos/proxmox/schematic.yaml` | `scripts/upgrade.sh`, then OpenTofu (4.4) |
| Kubernetes version | `kubernetes_version` in `opentofu/talos/variables.tf` | `talosctl upgrade-k8s` first, then OpenTofu (4.5) |
| Cilium values or version | `talos/lab/cilium/values.yaml`; version in `argocd/apps/cilium.yaml` and `CILIUM_VERSION` in `env.sh` | Argo CD, synced by hand ([9.4](09-GitOps-ArgoCD.md#94-working-with-it)) |
| LoadBalancer pool, L2 policy | `talos/lab/cilium/lb-pool.yaml` | Argo CD (`cilium-config`, automatic) |
| Platform components and apps | `apps/kubernetes/talos/` | Argo CD ([chapter 9](09-GitOps-ArgoCD.md), [chapter 11](11-Apps.md)) |
| Proxmox API token | `opentofu/talos/proxmox.sops.yaml` | Read by the next `tofu` run ([README, Token](../../opentofu/talos/README.md#token)) |
| Cluster identity | `talos/lab/secrets.sops.yaml` | Never changed in place: new secrets mean a new cluster ([chapter 13](13-Rebuild-DR.md)) |

Renovate opens PRs for the Talos and Cilium versions in `talos/lab/` and for the charts and images in `apps/kubernetes/talos/`; the Talos and Cilium ones are never merged automatically ([9.5](09-GitOps-ArgoCD.md#95-keeping-versions-current-renovate-live)).

## 4.2 Change a machine config patch

**1. Edit and merge.** Change the patch or node file on a branch, open a PR, merge it, then `git switch main` and `git pull` as above.

**2. Render the new configs for a preview.** `gen.sh` builds the same configs OpenTofu does (base config plus `common.yaml`, the role's patch and the node file), writes them to `talos/lab/rendered/<name>.yaml` and validates each with `talosctl validate --mode metal --strict`:

```bash
talos/lab/scripts/gen.sh
```

One difference: `gen.sh` doesn't pass a Kubernetes version, so `talosctl` uses its own default, while OpenTofu uses `kubernetes_version` from `variables.tf`. The preview below shows any such difference; if the diff shows more than your change, stop and find out why before applying.

**3. Preview on one node.** Start with a worker. The dry run shows the diff and changes nothing:

```bash
talosctl -n 10.10.30.61 apply-config -f talos/lab/rendered/w1.yaml --dry-run
```

**4. Try it.** For anything that could cut you off (the host firewall rules in `common.yaml`, `controlplane.yaml` and `worker.yaml`, links, addresses), use try mode first, as the comment in `common.yaml` says. Talos applies the config and rolls it back by itself after the timeout (one minute by default), so a mistake can't lock you out:

```bash
talosctl -n 10.10.30.61 apply-config -f talos/lab/rendered/w1.yaml --mode=try
```

Check what you changed while the try runs.

**5. Apply with OpenTofu.** OpenTofu is the record of what each node runs. It sends the new config to **every** node whose config changed, all in the same run, with no health check between nodes. To go one node at a time, target each node's apply resource, check the node, then do the next:

```bash
cd opentofu/talos
```

```bash
tofu plan
```

```bash
tofu apply -target='talos_machine_configuration_apply.node["w1"]'
```

Do the other workers the same way, then the control planes one at a time, never all control planes at once. Finish with a plain plan, which must show no changes:

```bash
tofu plan
```

Talos reboots a node only if the change needs it. One exception from the patches: etcd reads its arguments only at start, so a change to `cluster.etcd.extraArgs` needs a reboot of each control plane, one at a time ([12.3](12-Operations.md#123-reboot-or-shut-down-a-node-properly)). The controller-manager and scheduler pick up their `extraArgs` within about 20 seconds.

**6. Save the encrypted state** ([2.3](02-Build-From-Code.md#23-build), step 5) and commit it in a PR.

The plain `talosctl apply-config` way, without OpenTofu, is in [12.2](12-Operations.md#122-change-a-nodes-configuration). It works, but the next `tofu apply` re-sends OpenTofu's own version of the config, so always finish with OpenTofu.

## 4.3 Add, move or replace a node

**Add a node:** a line in `talos/lab/nodes.txt` (name, role, IP, MAC, VM ID, Proxmox host), a `talos/lab/nodes/<name>.yaml` copied from a node of the same role (change hostname, MAC and address), then `tofu plan` and `tofu apply`: the new VM boots the ISO on its cloud-init address and gets its config. The worker steps (Longhorn, the TrueNAS NFS share) are in [12.8](12-Operations.md#128-add-a-worker). Also:

- A new **control plane** must be added to the `etcd` firewall rule in `patches/controlplane.yaml`, which lists the three control-plane addresses one by one.
- Add the new VM ID to the PBS job `talos-nodes` in `proxmox/backup-jobs.json`, which lists the VM IDs (`901,902,903,904,905,906`).
- Proxmox hosts other than pve-srv-2/3/4 need an entry in `pve_nodes` in `variables.tf`.

**Move a node to another host:** changing the host column recreates the VM. On a cluster with data you keep, move one node at a time: drain it, run `talosctl etcd leave` first for a control plane, and wait for Longhorn to be healthy in between ([opentofu/talos/README.md](../../opentofu/talos/README.md#sizes-3-hosts-30-gib-each)).

**Replace a broken node:** the worker and control-plane cases (drain, `etcd remove-member` for a control plane, Longhorn) are in [13.2](13-Rebuild-DR.md#132-scenarios). To recreate one VM from OpenTofu, replace both the VM and its config apply, so the new, empty VM gets its config again:

```bash
tofu apply -replace='proxmox_virtual_environment_vm.node["w1"]' -replace='talos_machine_configuration_apply.node["w1"]'
```

> [!NOTE]
> The next rebuild changes the VM IDs from 901-906 to 351-353 and 361-363, changes the MACs, and adds a second network card on VLAN 40 for storage (`net1`, `10.10.40.<id>`). It is on a branch that is not merged yet (issue #363). Until then, everything on this page uses the IDs and MACs in `nodes.txt` on `main`.

## 4.4 Upgrade Talos

The runbook, with the one-node-at-a-time rule and the Longhorn waits, is [12.4](12-Operations.md#124-upgrade-talos). In short:

1. If the extensions change, edit `talos/proxmox/schematic.yaml` and get the new schematic ID from the Image Factory (12.4 has the command).
2. Put the new version and schematic in `talos/lab/env.sh` (`TALOS_VERSION`, `SCHEMATIC`) and the new installer image in `patches/common.yaml`. PR, merge.
3. Roll the nodes, control planes first, one at a time with a health check between nodes, and after each worker a wait until every attached Longhorn volume is healthy again. `--plan` first shows which nodes would be upgraded:

   ```bash
   talos/lab/scripts/upgrade.sh
   ```

4. Bring OpenTofu in line. OpenTofu reads the version and schematic from `env.sh`, so the plan shows new machine configs. It keeps each host's install ISO as it is (the VMs still have it in their CD drive, and deleting it would stop them cold-starting); a node's version comes from the installer image, not the ISO. Read the plan, apply, and save the state:

   ```bash
   tofu plan
   ```

Changing the installer image in the machine config alone does not upgrade a running node: only `talosctl upgrade` (which `upgrade.sh` runs) does. That is why step 3 comes before step 4.

## 4.5 Upgrade Kubernetes

The runbook is [12.5](12-Operations.md#125-upgrade-kubernetes). The order matters, as the comment in `opentofu/talos/talos.tf` says:

1. `talosctl upgrade-k8s --to <version>` (with `--dry-run` first): it rolls the control plane, then the kubelets.
2. Then set `kubernetes_version` in `opentofu/talos/variables.tf` to the same version. PR, merge.
3. `tofu plan` should show only the machine configs changing to what the nodes already run. Apply and save the state.

Never the other way round: the version in `variables.tf` goes into every machine config, so applying a version the cluster doesn't run rolls Kubernetes to that version without `upgrade-k8s`'s checks.

## 4.6 Talos config cheat sheet

Talos 1.14 uses a multi-document config: most settings are their own typed documents (`kind: …`). A patch document with the same `kind` (and `name`) is merged into the generated one; `$patch: delete` removes a document. Older guides use `machine.network.*` and `machine.install.*`; those patches don't apply to this version. The documents used in `talos/lab/`:

| Need | Document |
|---|---|
| Install disk and image | `UnattendedInstallConfig` |
| DNS servers | `ResolverConfig` |
| Hostname | `HostnameConfig` (delete the generated one first) |
| Stable NIC name | `LinkAliasConfig` (CEL on MAC) |
| Static IP and routes | `LinkConfig` |
| API VIP | `Layer2VIPConfig` |
| Extra data disk | `UserVolumeConfig` |
| kubelet node IP | `KubeNodeConfig` (`nodeIP.validSubnets`) |
| kubelet settings | `KubeletConfig` |
| No Flannel, no kube-proxy | delete `KubeFlannelCNIConfig`; `KubeProxyConfig` with `enabled: false` |
| Manifests applied at bootstrap | `KubeExternalManifestConfig` |
| Controller-manager and scheduler flags | `KubeControllerManagerConfig`, `KubeSchedulerConfig` (`extraArgs`) |
| Talos API from pods | `KubeTalosAPIAccessConfig` |
| Host firewall | `NetworkDefaultActionConfig` (default action), `NetworkRuleConfig` (one per allowed port set) |
| etcd advertised subnet and flags | `cluster.etcd` (still the v1alpha1 form) |

Exact schema for your version: `talosctl docs ./talos-docs --config`.

Next: [5 · Networking: Cilium](05-Networking-Cilium.md)
