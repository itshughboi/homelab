# 2. Build from code

Goal: six installed Talos nodes on their static IPs, etcd running on the three control planes, and a `talosconfig` on your Mac. Everything here is done by Terraform in `terraform/talos/`, reading its inputs from `talos/lab/`. Cilium and Argo CD come next, in [3 · Bootstrap GitOps](03-Bootstrap-GitOps.md).

This chapter replaces the first lab's build by hand (chapters 2 to 4 until 2026-12-01). How the cluster was built by hand before Terraform: [prerequisites](_sunset/02-Prerequisites.md), [Proxmox VMs](_sunset/03-Proxmox-VMs.md), [Talos install](_sunset/04-Talos-Install.md); kept for reference, not maintained. Those pages still explain each Talos step in detail, but their addresses, VM IDs and sizes are the old lab's.

> [!NOTE]
> The next rebuild changes the VM IDs from 901-906 to 351-353 (control planes) and 361-363 (workers), changes the MACs, and adds a second network card on VLAN 40 for storage (`net1`, `10.10.40.<id>`). That work is on a branch that is not merged yet (issue #363). This page describes the code on `main`.

## 2.1 The inputs

Terraform and the helper scripts read the same files. Change these, never a copy.

| File | What it holds | Who reads it |
|---|---|---|
| `talos/lab/nodes.txt` | One line per node: name, role, IP, MAC, VM ID, Proxmox host (its management IP) | Terraform (`main.tf`: one VM and one machine config per line); the scripts, through `nodes` and `cp_ips` in `env.sh` |
| `talos/lab/env.sh` | Cluster name (`talos-minipc`), `TALOS_VERSION`, `SCHEMATIC`, `INSTALLER`, `VIP`, `CILIUM_VERSION`, the `TALOSCONFIG`/`KUBECONFIG` paths and the `talos-ro` shortcut | Terraform (reads `TALOS_VERSION`, `CLUSTER_NAME`, `VIP` and `SCHEMATIC` with a regex); every script; your shell (`source` it) |
| `talos/lab/patches/common.yaml` | Every node: installer image and install disk (`/dev/sda`), DNS (BIND9 `10.10.10.8` only), kubelet node IP subnet, kubelet serving certificates, the host firewall (default block plus shared rules) | Terraform (`talos.tf`); `scripts/gen.sh` |
| `talos/lab/patches/controlplane.yaml` | Control planes: etcd advertised subnet and metrics, controller-manager and scheduler metrics, the `os:etcd:backup` Talos API role for `kube-system`, no Flannel, no kube-proxy, kubelet-serving-cert-approver and metrics-server manifests, control-plane firewall rules | Terraform; `scripts/gen.sh` |
| `talos/lab/patches/worker.yaml` | Workers: the Longhorn data disk (`UserVolumeConfig`, mounted at `/var/mnt/longhorn`), worker firewall rules (Talos API, Home Assistant) | Terraform; `scripts/gen.sh` |
| `talos/lab/nodes/<name>.yaml` | Per node: hostname, MAC to `net0` alias, static IP and gateway, and the API VIP on control planes | Terraform; `scripts/gen.sh` |
| `talos/lab/secrets.sops.yaml` | The cluster identity: CAs, keys, tokens (SOPS, homelab and Mac keys) | Imported once into the Terraform state (2.3); `scripts/gen.sh` |
| `terraform/talos/variables.tf` | Proxmox endpoint, host map (management IP to node name), VM sizes, datastores, bridge, VLAN, gateway, DNS, `kubernetes_version` | Terraform |
| `terraform/talos/proxmox.sops.yaml` | API token for `terraform@pve` (SOPS, homelab and Mac keys) | Terraform (the `sops` provider decrypts it in memory) |
| `talos/proxmox/schematic.yaml` | The Image Factory extensions (qemu-guest-agent, iscsi-tools, util-linux-tools); its ID is `SCHEMATIC` in `env.sh` | You, when the extension list changes ([12.4](12-Operations.md#124-upgrade-talos)) |
| `talos/lab/cilium/values.yaml`, `lb-pool.yaml` | Cilium Helm values; the LoadBalancer IP pool and L2 announcement policy | `scripts/bootstrap.sh`; the Argo CD apps `cilium` and `cilium-config` (chapter 3) |

Each node's machine config is the generated base config plus three patches, in this order: `common.yaml`, the role's patch, then `nodes/<name>.yaml` (`config_patches` in `terraform/talos/talos.tf`). What each setting does and why is explained in the retired [install chapter](_sunset/04-Talos-Install.md#42-the-patches) and in the comments of the patch files.

The installer image is written twice: `INSTALLER` in `env.sh` and `installer.image` in `patches/common.yaml`. `scripts/gen.sh` stops if they differ; Terraform does not check. Keep them equal.

### Address plan (VLAN 30, 10.10.30.0/24)

Static addresses live in the machine configs. VLAN 30 has no DHCP: in maintenance mode each VM gets its address from the Proxmox cloud-init drive instead.

| Address | Use |
|---|---|
| 10.10.30.254 | Gateway |
| 10.10.30.50 | Kubernetes API VIP (held by one control plane at a time) |
| 10.10.30.51-53 | cp1-cp3 |
| 10.10.30.61-63 | w1-w3 |
| 10.10.30.70-79 | LoadBalancer pool (`talos/lab/cilium/lb-pool.yaml`): .70 Syncthing, .71 Traefik, .72 AdGuard, .73 truenas-graphite, .74 Alertmanager peer |
| 10.10.10.8 | BIND9 on Athena, the only DNS server the nodes use |
| 10.244.0.0/16 | Pod network (cluster-internal, `ipv4NativeRoutingCIDR` in the Cilium values) |

## 2.2 What must exist first

- **The mini-PC Proxmox cluster.** pve-srv-2, -3 and -4 at 10.10.10.2, .3 and .4 (`pve_nodes` in `variables.tf`), API at `https://10.10.10.2:8006/`, storage `local-lvm` (VM disks) and `local` (ISOs), bridge `vmbr0` carrying VLAN 30. Each host gives 26 of its 30 GiB to its two Talos VMs ([terraform/talos/README.md](../../terraform/talos/README.md#sizes-3-hosts-30-gib-each)).
- **The Proxmox API token** `terraform@pve!tf` (role `Terraform`), encrypted in `terraform/talos/proxmox.sops.yaml`. How it was made and how to rotate it: [terraform/talos/README.md](../../terraform/talos/README.md#token).
- **BIND9 on Athena** (10.10.10.8) answering the nodes' queries: they pull the installer image and every container image through it. ExternalDNS later writes `*.talos.hughboi.cc` with the TSIG key in `apps/kubernetes/talos/platform/bind9-tsig.sops.yaml` ([chapter 7](07-Certificates-DNS-Ingress.md)).
- **Gitea on Athena** (`http://10.10.10.8:3000`): Argo CD reads the repo from it in chapter 3.
- **A route from your Mac to VLAN 30.** Terraform's Talos provider talks to every node on its own IP, and so do `talosctl` and `kubectl`. Away from home that goes through the Tailscale gateway, which must advertise 10.10.30.0/24 (`talos/lab/TEST-RESULTS.md`).
- **Your age key.** The Mac key is at `~/Library/Application Support/sops/age/keys.txt` (the homelab key on Athena decrypts the same files; both are backed up in Vaultwarden, [chapter 8](08-Secrets-SOPS.md)). It decrypts the cluster secrets, the Proxmox token and the Terraform state.
- **The SSH key** `~/.ssh/homelab-mac_id_ed25519`: not needed by Terraform, but `scripts/verify.sh` uses it to run checks from the Proxmox hosts.

### Tools on the Mac

| Tool | Version | Used by |
|---|---|---|
| `terraform` | 1.9 (`required_version = "~> 1.9"` in `versions.tf`; CI checks with the same) | `terraform/talos` |
| `sops`, `age` | any current | Terraform state copy, secrets, every script |
| `talosctl` | exactly `TALOS_VERSION` in `env.sh` (v1.14.4) | scripts, day-2 work |
| `kubectl` | within one minor of the cluster (v1.37) | scripts, day-2 work |
| `helm` | any current | `scripts/bootstrap.sh`, `deploy.sh` |
| `kustomize`, `ksops` | ksops v4.5.1, as Argo CD uses | `deploy.sh` (it checks for `helm`, `kustomize`, `ksops` and `sops`) |
| `jq` | any | `scripts/upgrade.sh`, `scripts/apply.sh` |

The tools that come from Homebrew:

```bash
brew install helm kustomize sops age jq
```

`talosctl` at the exact version:

```bash
curl -fsSL -o ~/.local/bin/talosctl https://github.com/siderolabs/talos/releases/download/v1.14.4/talosctl-darwin-arm64
```

`kubectl` at the cluster's minor version:

```bash
curl -fsSL -o ~/.local/bin/kubectl https://dl.k8s.io/release/v1.37.0/bin/darwin/arm64/kubectl
```

`ksops`:

```bash
curl -fsSL https://github.com/viaduct-ai/kustomize-sops/releases/download/v4.5.1/ksops_4.5.1_Darwin_arm64.tar.gz | tar -xz -C ~/.local/bin ksops
```

Make them executable (`~/.local/bin` must be on your `PATH`):

```bash
chmod +x ~/.local/bin/talosctl ~/.local/bin/kubectl ~/.local/bin/ksops
```

*Verify* your age key reaches both encrypted inputs:

```bash
sops -d talos/lab/secrets.sops.yaml >/dev/null && echo "cluster secrets OK"
```

```bash
sops -d terraform/talos/proxmox.sops.yaml >/dev/null && echo "Proxmox token OK"
```

## 2.3 Build

All commands run from the repo root on `main`, unless a step says otherwise.

**1. Go to the Terraform folder and initialise it** (downloads the providers pinned in `.terraform.lock.hcl`):

```bash
cd terraform/talos
```

```bash
terraform init
```

**2. Get the state.** The state holds the cluster secrets and the machine configs. It lives only on the Mac (`terraform.tfstate`, git-ignored), with an encrypted copy in git.

If a state exists already (a rebuild), restore it from the encrypted copy and skip to step 3:

```bash
sops -d terraform.tfstate.sops.json > terraform.tfstate && chmod 600 terraform.tfstate
```

Only for a fresh state (no state anywhere): import the cluster identity from git, so Terraform builds the same cluster the secrets describe:

```bash
T=$(mktemp -d); sops -d ../../talos/lab/secrets.sops.yaml > $T/s.yaml
terraform import talos_machine_secrets.this $T/s.yaml; rm -rf $T
```

**3. Plan.** Read every line. On a fresh build expect only additions. There must never be a change to `talos_machine_secrets`: it has `prevent_destroy`, and `talos_version` is in `ignore_changes` because changing it would regenerate every certificate and key.

```bash
terraform plan
```

Before every apply, check that `kubernetes_version` in `variables.tf` is what the cluster runs (on a running cluster: `kubectl version`). The value goes into every machine config, so a stale one would roll Kubernetes back ([4.5](04-Changing-The-Cluster.md#45-upgrade-kubernetes)).

**4. Apply.**

```bash
terraform apply
```

**5. Save the encrypted state** (after every apply), then commit `terraform.tfstate.sops.json` on a branch and open a PR as usual:

```bash
sops -e --input-type json --output-type json --filename-override terraform.tfstate.sops.json terraform.tfstate > terraform.tfstate.sops.json
```

### What `terraform apply` does

| Order | Resource | What happens |
|---|---|---|
| 1 | `proxmox_download_file.talos_iso` | Downloads the Talos **nocloud** ISO for `SCHEMATIC` and `TALOS_VERSION` from `factory.talos.dev` to `local` on each host that has a node, named `talos-<version>-<first 8 of schematic>-nocloud.iso` |
| 2 | `proxmox_virtual_environment_vm.node` | One VM per line of `nodes.txt`: name `talos-<name>`, the VM ID and host from that line, q35 and OVMF, CPU type `host`, no ballooning, guest agent on, a 32 GiB OS disk (`scsi0`), a 100 GiB Longhorn disk (`scsi1`) on workers, one NIC on `vmbr0` with VLAN tag 30 and the fixed MAC, and a cloud-init drive with the static IP, gateway and DNS for maintenance mode. Boot order disk then ISO, so an empty disk boots the ISO. Start at boot: control planes first, workers 30 s later; tags `talos`, `terraform` and the role |
| 3 | `talos_machine_secrets.this` | The imported cluster identity (never created or changed here) |
| 4 | `data.talos_machine_configuration.node` | Builds each node's config: cluster endpoint `https://10.10.30.50:6443`, `TALOS_VERSION`, `kubernetes_version`, the three patches |
| 5 | `talos_machine_configuration_apply.node` | Sends each node its config on its own IP while it is in maintenance mode. Talos installs to `/dev/sda` with the installer image from `common.yaml`, reboots from disk and comes up on the same static IP from its machine config |
| 6 | `talos_machine_bootstrap.this` | Bootstraps etcd once, on the first control plane in `nodes.txt` (cp1); the other two join |
| 7 | `talos_cluster_kubeconfig.this` | Fetches a kubeconfig into the state only. It is not written to disk: `scripts/bootstrap.sh` writes the kubeconfig (2.4) |
| 8 | `local_sensitive_file.talosconfig` | Writes the admin `talosconfig` to `talos/lab/rendered/talosconfig` (mode 0600), with the three control-plane IPs as endpoints and nodes |

The only output lists the nodes:

```bash
terraform output nodes
```

When the apply finishes, the nodes are installed and etcd runs, but every node is **NotReady**: there is no CNI yet (Flannel is deleted in `controlplane.yaml` on purpose). Cilium comes in chapter 3.

After install Terraform ignores the CD-ROM and cloud-init drive (`ignore_changes` in `main.tf`), so later plans don't fight over them.

## 2.4 talosconfig and kubeconfig

Load the environment in every shell you use for the cluster. It points `TALOSCONFIG` and `KUBECONFIG` at `talos/lab/rendered/`:

```bash
source talos/lab/env.sh
```

| File in `talos/lab/rendered/` (git-ignored) | What | Made by |
|---|---|---|
| `talosconfig` | Talos admin credential (`os:admin`) for every node | Terraform (2.3) |
| `kubeconfig` | Kubernetes cluster-admin | `scripts/bootstrap.sh` (chapter 3), with `talosctl kubeconfig` |
| `talosconfig-reader` | Read-only Talos credential (`os:reader`), valid one year | `scripts/bootstrap.sh`, if it doesn't exist yet |
| `secrets.yaml`, `controlplane.yaml`, `worker.yaml`, `<name>.yaml` | Plaintext secrets (deleted when the script ends) and full machine configs | `scripts/gen.sh`, only when you preview a change ([chapter 4](04-Changing-The-Cluster.md)) |

To fetch a kubeconfig without running `bootstrap.sh` (for example on a second machine with the restored state):

```bash
talosctl -n 10.10.30.51 kubeconfig talos/lab/rendered/kubeconfig --force
```

`.gitignore` excludes `talos/lab/rendered/`; gitleaks (pre-commit hook and CI) is the second line of defence. The repo is mirrored publicly.

## 2.5 The read-only talosconfig

`rendered/talosconfig` can apply configs, reboot, wipe disks and read the machine config, which contains the cluster's CA private keys. For looking around, use the read-only credential that `scripts/bootstrap.sh` creates. `env.sh` defines `talos-ro` as `talosctl --talosconfig rendered/talosconfig-reader`:

```bash
talos-ro get members
```

```bash
talos-ro -n 10.10.30.61 logs kubelet
```

| Role | Allows | Here |
|---|---|---|
| `os:admin` | Everything | `rendered/talosconfig`: for changes (apply, upgrade, reboot) |
| `os:reader` | Reads without secrets: resources, logs, dmesg, etcd status | `rendered/talosconfig-reader`: everyday use |
| `os:etcd:backup` | etcd snapshots only | The etcd-backup CronJob ([12.9](12-Operations.md#129-etcd-backups)) |

The reader can't run `talosctl health` (its etcd check is refused); run that with the admin config. To renew the reader after a year, delete the file and run `scripts/bootstrap.sh` again ([12.10](12-Operations.md#1210-credentials-that-expire)).

## 2.6 Verify

Right after `terraform apply`, before Cilium:

```bash
talosctl -n 10.10.30.51 etcd members
```

Three members, none a learner.

```bash
talosctl -n 10.10.30.51 get extensions
```

`qemu-guest-agent`, `iscsi-tools`, `util-linux-tools` and the `schematic` entry with the ID from `env.sh`.

After chapter 3 (Cilium, kubeconfig), the cluster-level checks:

```bash
kubectl get nodes -o wide
```

Six nodes Ready, on their static IPs.

```bash
talosctl -n 10.10.30.51 health --wait-timeout 10m
```

```bash
kubectl get csr
```

Every kubelet serving certificate `Approved,Issued`.

```bash
kubectl top nodes
```

metrics-server answers. The end-to-end check, `talos/lab/scripts/verify.sh`, needs Argo CD and the apps too, so it is the last step of [chapter 3](03-Bootstrap-GitOps.md#35-what-done-looks-like).

Next: [3 · Bootstrap GitOps](03-Bootstrap-GitOps.md)
