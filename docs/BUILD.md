# Build guide: from bare metal to the running homelab

This is **the** rebuild guide. Follow it top to bottom: each phase needs the ones before it.
Every phase has the same shape:

- **Why:** what the phase achieves, in one sentence.
- **You need:** what must exist first.
- **Do:** the steps, with the exact commands or where to click.
- **Verify:** what success looks like. Don't move on until it passes.

The details live in the section docs; this page links to them instead of copying them.
A one-screen version of this page is [QUICKSTART.md](QUICKSTART.md).

> [!NOTE] What runs today (2026-12-08)
> **pve-srv-1 (10.10.10.1)**, a standalone Proxmox host, runs **Athena** (10.10.10.8: BIND9, Gitea, Semaphore, and the database that holds the OpenTofu state), **dock-prod** (10.10.10.10: Traefik and most apps), the **monitor** VM (10.10.10.12: Prometheus, Alertmanager, Grafana, Loki), the CI **runner** VM (10.10.10.11), **TrueNAS**, **PBS** and a **Tailscale gateway**. Three mini PCs (**pve-srv-2/3/4**) form their own Proxmox cluster and run the **Talos cluster** (VMs 901-906, VLAN 30, one control plane and one worker per mini PC, built with OpenTofu: Phase 9).
> k3s was designed but never built; its record is in [_sunset/7-k3s](_sunset/7-k3s/index.md).

## Words used on this page

| Word | Meaning |
|---|---|
| **Proxmox (PVE)** | The software on each server that runs virtual machines. Web UI on port 8006. |
| **VM** | Virtual machine: a computer simulated by Proxmox. Each has a number (VM ID), e.g. 110. |
| **Template** | A VM kept only to copy ("clone") new VMs from. Ours is VM 9026 (Ubuntu 26.04), built by OpenTofu. |
| **Cloud-init** | Sets a cloned VM's user, SSH key and IP on its first boot. |
| **Passthrough** | Giving a VM a real disk or GPU directly, instead of a virtual one. |
| **VLAN** | A separate virtual network on the same cables (e.g. 10 = management, 40 = storage). |
| **Bridge (vmbr)** | Proxmox's virtual switch that connects VMs to the real network port. |
| **Cluster / quorum** | Several Proxmox hosts managed as one. Quorum = the majority of hosts that must be up to change anything. |
| **PBS** | Proxmox Backup Server: stores whole-VM backups. |
| **SOPS + age** | How secrets are stored encrypted in git. The **age private key** decrypts them. |
| **Semaphore** | Web UI on Athena that runs Ansible playbooks (scripted server changes). |

## Restore or rebuild?

There are two ways back, and the fast one depends on which disks survived:

- **Restore (fast).** If the PBS hard disks (2× 8 TB) and the TrueNAS SSDs in pve-srv-1 survived,
  do Phases 1, 2 and 4, then **restore** Athena (VM 108) in Phase 5, and dock-prod (VM 110), the monitor (VM 112) and the Tailscale gateway (VM 1000) from PBS in the phases that build them, instead of building them. The runner (VM 111) is not backed up on purpose: OpenTofu rebuilds it in Phase 6. The Talos VMs are in PBS too (namespace `talos`), or are rebuilt with OpenTofu: Phase 9. PBS and TrueNAS themselves are not in a backup job: you rebuild those two VMs and re-attach their disks.
- **Rebuild (slow).** Nothing survived, or you want clean machines: every phase, in order. Data then
  comes only from what is stored off the host, which today is almost nothing
  ([Backup-Recovery.md](Backup-Recovery.md)).

> [!NOTE] TODO(owner): Is the TrueNAS configuration (shares, users, tasks) exported anywhere, or is
> [4-storage/TrueNAS](4-storage/TrueNAS/README.md) the only record?

---

## Before you start

**Why:** a rebuild stalls on a missing key far more often than on a broken command.

**You need:**

- A laptop (the Mac) with `git`, `ansible`, `tofu` (OpenTofu 1.10 or newer, for every folder under `opentofu/`: [opentofu/README.md](../opentofu/README.md)), `jq`, `sops` and `age`. For the
  Talos phases also `talosctl`, `kubectl` and `helm` at the versions in
  [9-talos/02-Build-From-Code](9-talos/02-Build-From-Code.md#tools-on-the-mac).
- The SSH key `~/.ssh/homelab-mac_id_ed25519` ([how it's made](2-proxmox/provisioning/README.md#ssh-keys)).
- The **age private key** (Vaultwarden, or the paper copy). Without it no secret in the repo can
  be decrypted, and there is no way to recover them.
- A Cloudflare API token (for TLS certificates) and the Proxmox VE ISO (`proxmox-ve_9.2-1.iso`).
- One USB stick.
- The repo. Gitea is gone in a full rebuild, so clone the private GitHub copy (it is complete: history and the encrypted secrets; the public `itshughboi/homelab` is a filtered snapshot and cannot rebuild anything). It needs your GitHub login:
  ```sh
  git clone https://github.com/itshughboi/homelab-mirror.git homelab && cd homelab
  ```

**How Ansible is run on this page.** Until Semaphore exists (Phase 5), you run playbooks from the
laptop. The inventory (the list of hosts) is [`ansible/inventories/hosts.ini`](../ansible/inventories/hosts.ini)
and `ansible/ansible.cfg` loads it for you, so always run from the `ansible/` folder:

```sh
cd ansible
ansible-playbook playbooks/<path>/main.yaml --check --diff -l <host> \
  -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519      # preview, change nothing
ansible-playbook playbooks/<path>/main.yaml -l <host> \
  -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519      # for real
```

`-l` limits a run to one host. The `-e ansible_ssh_private_key_file=…` part is needed only from
the laptop: the inventory sets Athena's key, and that setting wins over `--private-key`, so
`--private-key` alone fails with "no such identity". The index of every playbook is [ansible/playbooks/README.md](../ansible/playbooks/README.md).

---

## Phase 1 — Network (UniFi)

**Why:** every server needs its VLANs, switch ports and firewall rules before it can talk to anything.

**You need:** the UniFi gateway (UXG Max) and switch powered on, and access to their settings.

> [!NOTE] TODO(owner): The UniFi controller is a Docker app on dock-prod, so in a full rebuild it's
> gone too. How do you reach the network settings before dock-prod is back: the UXG's own UI, or a
> controller backup restored somewhere else?

**Do** (the network is kept as files in `network/unifi/` and applied with `scripts/unifi-*.sh`: each script shows a plan and only writes with `--apply`, see [network/unifi/README.md](../network/unifi/README.md); background in [1-networking](1-networking/README.md)):

1. **Networks:** the VLANs are `network/unifi/networks.tsv` (Management untagged, 20 OOB, 30 Talos, 40 Storage, 50 IoT, 60 Home, 70 Guest, 80 Tailscale, 81 WireGuard, 90 Torrent, 99 Provisioning), DHCP pools and DNS per network are `network/unifi/dhcp.tsv`, Wi-Fi is `network/unifi/wifi.tsv`. Run `scripts/unifi-networks.sh`, `scripts/unifi-dhcp.sh` and `scripts/unifi-wifi.sh`, read the plan, then run each with `--apply`. Creating a network through the script has not been tried against a live controller yet (the table in the README says what is proven); if it fails, create the network in the UI (**Settings → Networks**) with the values from the file and run the script again. A Wi-Fi network is always created in the UI: its password is not in git.
2. **Ports:** set each Proxmox server's port to carry all VLANs (a "trunk"):
   [Switch ports](1-networking/Unifi/Assignments/Switch_Port_Assignments.md).
3. **Firewall:** the custom policies are in `network/unifi/firewall.yaml` (`scripts/unifi-firewall.sh diff` compares it with the controller, `apply` writes; background in [Firewall/Rules.md](1-networking/Unifi/Firewall/Rules.md)). Add **every** rule
   while the default policy is still *Allow All*, and only then switch the default to *Block*.
   Keep the `MGMT → MGMT ANY` rule: without it you lock yourself out (it happened in June 2026;
   the way back is [Firewall/Recovery.md](1-networking/Unifi/Firewall/Recovery.md)).
4. **Security** baseline (IPS, region blocking): [Security](1-networking/Unifi/Security/README.md).

**Verify:** from a laptop on the management network, `ping 10.10.10.254` answers. A phone on the
guest or IoT Wi-Fi **cannot** open `http://10.10.10.10`.

---

## Phase 2 — Proxmox on pve-srv-1

**Why:** pve-srv-1 is the main server; every VM in this guide runs on it.

**You need:** Phase 1, the USB stick, the ISO.

**Do:**

1. **Install Proxmox.** pve-srv-1 can't use the normal install method (it *is* the answer
   server), so it gets its own ISO with its answers baked in:
   [bootstrap/per-node-iso](../bootstrap/per-node-iso/README.md). Building that ISO needs another
   Proxmox machine (a mini PC works). If there is none, use the stock ISO and click through the
   installer with the *last resort* values in the [bootstrap runbook](../bootstrap/README.md#when-it-goes-wrong)
   (IP `10.10.10.1/24`, gateway `10.10.10.254`, hostname `pve-srv-1`).
   The installer only touches the NVMe disk: the PBS and TrueNAS disks are left alone.
2. **Log in.** A reinstalled host has new SSH host keys, so forget the old one first:
   ```sh
   ssh-keygen -R 10.10.10.1
   ssh -i ~/.ssh/homelab-mac_id_ed25519 root@10.10.10.1
   ```
   Web UI: `https://10.10.10.1:8006`, user `root`, realm *Linux PAM*.
3. **Package sources.** In the UI: **pve-srv-1 → Updates → Repositories**: disable the
   *enterprise* repositories, add *No-Subscription*. Then **Updates → Refresh → Upgrade**.
   Rotate the root password afterwards: the hash in the answer files is in a public repo.
4. **Network bridges, by hand.** pve-srv-1's network is not managed by Ansible (the
   network-setup playbook skips it: its file has more ports and bridges than the template). In
   **pve-srv-1 → System → Network** create: `vmbr1` (VLAN aware, ports `enp42s0`, IP
   `10.10.10.1/24`, gateway `10.10.10.254`, MTU 9000, with `enp42s0` at MTU 9000 too) and
   `vmbr1.40` (VLAN 40, no IP, MTU 9000), then **Apply Configuration**. Layout and reasons:
   [2-proxmox/pve/Virtual Interfaces](2-proxmox/pve/Virtual%20Interfaces.md).
5. **SSH keys only, and host metrics:**
   ```sh
   ansible-playbook playbooks/ubuntu/ssh-baseline/main.yaml -l pve-srv-1 -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ansible-playbook playbooks/proxmox/node-exporter/main.yaml -l pve-srv-1 -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ```
6. **GPU passthrough** for the Intel Arc A380 (dock-prod's Jellyfin/Immich use it):
   [2-proxmox/pve/gpu-passthrough](2-proxmox/pve/gpu-passthrough/README.md). Do it now: it
   needs a host reboot.
7. **A real certificate for the web UI** (by hand, once; this host is the reference the mini PCs copy from in Phase 3). In the UI: *Datacenter → ACME* → add an account named `Prod` (Let's Encrypt, your e-mail address) and a challenge plugin named `cloudflare` (DNS API *Cloudflare Managed DNS*, with the Cloudflare API token from "Before you start"). Then *pve-srv-1 → System → Certificates → ACME → Add*: challenge type DNS, plugin `cloudflare`, domain `pve-srv-1.hughboi.cc`, and *Order Certificates Now*. From then on open the host as `https://pve-srv-1.hughboi.cc:8006`; after `ansible-playbook playbooks/proxmox/ui-port-443/main.yaml` (it forwards port 443 to 8006 on every Proxmox host and to 8007 on PBS) the name also works without the port. Details: [2-proxmox/pve/README](2-proxmox/pve/README.md#certificate--login-pocket-id). The Pocket ID login comes in Phase 7, when Pocket ID exists.

**Verify:** the web UI loads; `ip -br addr` on pve-srv-1 shows `vmbr1` with `10.10.10.1` and a
`vmbr1.40` interface; SSH with a password is refused, with the key it works.

---

## Phase 3 — Mini PCs and their Proxmox cluster

**Why:** pve-srv-2/3/4 form their own three-node cluster (`homelab`), managed from one UI, to run
the Talos cluster. **pve-srv-1 stays standalone on purpose:** outside the cluster it never
depends on quorum, so the mini PCs can't freeze the host that runs everything else.

**You need:** Phase 2 (pve-srv-1 runs the answer server), the mini PCs cabled to their trunk ports.

**Do:**

1. **Install Proxmox on each mini PC** with one USB stick and the answer server on pve-srv-1:
   follow [bootstrap/README.md](../bootstrap/README.md) exactly. pve-srv-2 first, check it, then
   srv-3 and srv-4. It covers building the stick, BIOS settings, pinning each node's network
   port and every error seen so far ([TROUBLESHOOTING](../bootstrap/TROUBLESHOOTING.md)).
2. **Free repos and updates** on each new node (its enterprise repos need a subscription), then
   reboot. All nodes in the cluster should run the same version. From **Athena** (its key is on
   every node from the install), one node at a time:
   ```sh
   ssh hughboi@10.10.10.8
   cd ~/homelab/ansible
   ssh -i ~/.ssh/homelab-athena_id_ed25519 -o StrictHostKeyChecking=accept-new root@10.10.10.X hostname   # first contact: save the new host key (Ansible picks this key itself, from hosts.ini)
   ansible-playbook playbooks/proxmox/repos/main.yaml -l pve-srv-X --check --diff
   ansible-playbook playbooks/proxmox/repos/main.yaml -l pve-srv-X -e pve_reboot=true
   ```
   It turns the enterprise repos off, writes the no-subscription repo, runs a full upgrade and
   reboots if a new kernel came in. Check `pveversion` matches the other nodes afterwards.
   Two traps it handles (both hit by hand on pve-srv-4, 2026-11-07): a fresh install's
   `pve-enterprise.sources`/`ceph.sources` have **no** `Enabled:` line, so a `sed` on it changes
   nothing and `apt update` fails with `401 Unauthorized`; and nodes can't `scp` from each other
   (only the Mac and Athena keys are trusted).
3. **Network:** a VLAN-aware bridge on the node's one cabled port, so VMs can use any VLAN. First
   compare the NIC name in `ansible/inventories/host_vars/pve-srv-X.yaml` with `ip -br link`:
   ```sh
   cd ansible
   ansible-playbook playbooks/proxmox/network-setup/main.yaml -l pve-srv-2 --check --diff -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ansible-playbook playbooks/proxmox/network-setup/main.yaml -l pve-srv-2 -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ```
   (It never touches pve-srv-1, whose network is managed by hand.)
4. **Form the cluster.** Corosync (the cluster heartbeat) runs on the management IP over the one
   port for now ([Corosync](2-proxmox/pve/Corosync.md)):
   ```sh
   # once, on pve-srv-2:
   pvecm create homelab
   # on pve-srv-3, then pve-srv-4 (they must have no VMs yet):
   pvecm add 10.10.10.2
   ```
   `pvecm add` asks for pve-srv-2's root password (or use `--use_ssh` with keys).
5. **SSH keys only and metrics** on the new nodes: run `ssh-baseline` and `node-exporter` as in
   Phase 2 with `-l pve-srv-2` (then 3, 4). Rotate each root password.
6. **Certificates for the web UI** of every Proxmox host (ACME account, Cloudflare DNS plugin from SOPS, one certificate per host), through Semaphore or from the Mac:
   ```sh
   scripts/semaphore-run.sh proxmox-certificates
   ```
7. **On the tailnet** (break-glass access, tagged, no key expiry): `ansible-playbook playbooks/proxmox/tailscale/main.yaml -l pve-srv-2,pve-srv-3,pve-srv-4`, then check with `scripts/tailscale-devices.sh` ([5-security/Tailscale](5-security/Tailscale.md)). Do the same for pve-srv-1 here if it is not on the tailnet yet.

> [!CAUTION] Three nodes, two must agree
> There is no tie-breaker (QDevice), by choice. With one of the three mini PCs off the cluster
> carries on; with two off, the last one keeps its VMs running but can't start, stop or change
> anything. While only two nodes are joined, both must be up (`pvecm expected 1` on the survivor
> is the temporary way out). pve-srv-1 is never affected.

**Verify:** `pvecm status` on a mini PC shows `Quorate: Yes` and the mini PCs as members; the web
UI of any of them shows all of them under *Datacenter*. pve-srv-1's UI shows only itself.

---

## Phase 4 — Storage: TrueNAS and PBS

**Why:** TrueNAS holds the files (media, documents, backups); PBS holds the VM backups.

**You need:** Phase 2.

**Do — TrueNAS** (VM 105, built by hand, not from code): [4-storage/TrueNAS](4-storage/TrueNAS/README.md).
Create the VM, pass the 2× Samsung SSDs through, then create the mirror pool **`The Archive`**,
its datasets and NFS shares, and the two network cards (`10.10.10.5` for the UI, `10.10.40.5` with
MTU 9000 for data). If the SSDs survived, import the existing pool instead of creating one.

**Do — PBS** (VM 106, built by hand from the PBS installer ISO; `opentofu/pbs` is written to build it from code but is not applied yet): [4-storage/PBS](4-storage/PBS/README.md). In the README's order: create the VM and install PBS (§1, including the SSH baseline), pass the 2× 8 TB HDDs through and create the `zfs-backups` datastore, or import it if the disks survived (§2), repositories and updates (§3), notifications (§4), then add PBS to Proxmox as the storage `pbs` with the `proxmox/pbs-storage` playbook (template `proxmox-pbs-storage`) from the Mac (it gives each Proxmox installation a PBS login of its own that can write backups but not delete them; the mini-PC cluster's part needs Phase 3). The Homepage token (§8), the name `pbs.hughboi.cc` with its own certificate (`ansible/playbooks/backup/pbs-certificate`) and Pocket ID login (`ansible/playbooks/backup/pbs-sso`) can wait until Phases 5 to 9 are done.

The backup jobs and what PBS keeps are files in git: `scripts/pve-backup-jobs.sh --apply` creates the Proxmox jobs from `proxmox/backup-jobs.json`, and `scripts/pbs-jobs.sh --apply` sets PBS's prune, verify and garbage-collection jobs from `proxmox/pbs-jobs.json` ([Backup-Recovery.md](Backup-Recovery.md#pbs-vm-backups)).

**Verify:** the TrueNAS UI at `10.10.10.5` and PBS at `https://10.10.10.6:8007` load; in Proxmox,
**Datacenter → Storage** shows `pbs` as active, and its **Backups** tab lists the old backups if
the disks survived.

---
## Phase 5 — Athena: DNS, Git, Semaphore, secrets

**Why:** Athena is the control center: BIND9 answers every DNS lookup, Gitea holds the repo,
Semaphore runs the playbooks, and its `tofu-state` database holds the OpenTofu state of every other VM. It comes before OpenTofu (Phase 6) for that reason. After this phase the laptop is no longer needed.

**You need:** Phases 2 and 4, the age private key.

**Do — restore (if PBS has it):** UI → **pve-srv-1 → pbs → Backups** → pick the newest
`vm/108` → **Restore**. Start it, then skip to *Verify*.

**Do — fresh build:**

1. **Create the VM by hand.** Athena is in `opentofu/bootstrap` (its own folder: it runs the database that holds every other folder's state), as an imported VM that OpenTofu manages but can't build. In the Proxmox UI: VM ID 108, Ubuntu 26.04 from the cloud image or the ISO, 2 vCPU, 6 GB, a 50 GB disk, one NIC on `vmbr1` with MAC `BC:24:11:8D:65:48` (UniFi gives that MAC `10.10.10.8`). Then `scripts/tofu.sh bootstrap apply` from the Mac adopts it (its state is the encrypted file `opentofu/bootstrap/terraform.tfstate` in git, so it needs no database), and the plan shows what differs from the code.
2. **Install the management stack** (Docker, BIND9, Gitea, Semaphore, OpenTofu, SOPS, age; it clones the repo to `~hughboi/homelab`):
   ```sh
   cd ansible
   ansible-playbook playbooks/ubuntu/setup-athena/main.yaml -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519
   ```
3. **Put the age key back.** Restore the backed-up key; don't make a new one: a new key can't
   decrypt the secrets already in git. On Athena, copy it to `~/.config/sops/age/keys.txt`
   (mode 600) and to `/etc/sops/age/keys.txt` for Semaphore
   ([why two copies](8-gitops/sops-secrets.md)). `./scripts/age-setup.sh` then only confirms the
   key it finds.
4. **Push the repo into Gitea** (`http://10.10.10.8:3000`; create the `hughboi/homelab` repo first):
   ```sh
   git remote add gitea http://10.10.10.8:3000/hughboi/homelab.git
   git push gitea main
   ```
   Then in Gitea, **repo → Settings → Mirror Settings**: add the push mirror to the private `itshughboi/homelab-mirror` on GitHub, and run the `repo-mirror-check` playbook so a stalled mirror alerts. A fresh Gitea has no issues or PR history; they come back from a PBS restore, or from the nightly dump (next step).
5. **CI runner and its secrets:** register the Gitea Actions runner (part of the Gitea stack), and
   add the repo's Actions secrets: `SEMAPHORE_API_TOKEN` ([Deploy on merge](6-docker/Deploy-On-Merge.md)), `RENOVATE_TOKEN` ([Renovate](Renovate.md)) and `TAILSCALE_READONLY_CLIENT_ID` / `TAILSCALE_READONLY_CLIENT_SECRET` (the Tailscale check in CI).
6. **Semaphore:** `http://10.10.10.8:3001` → add the SSH key, the Gitea repo and the inventory ([3-athena: Semaphore setup](3-athena/index.md#semaphore-setup)), then create the task templates (`sops-deploy`, `bind9-deploy`, …) from git: `scripts/semaphore-templates.sh --apply` reads `ansible/semaphore/templates.json`. Semaphore itself has no schedules to recreate: the timed jobs are `ansible/semaphore/scheduled-jobs.tsv`, started by the scheduled-jobs timers on Athena (playbook `ansible/playbooks/ubuntu/scheduled-jobs`) with merge-watch's token from SOPS.
7. **Without a PBS restore: the data from the nightly dumps.** Gitea's database and data, Semaphore's database, the BIND zones and the OpenTofu state database are dumped every night, age-encrypted, and kept in restic on TrueNAS: [Backup-Recovery.md, "Athena from its dumps"](Backup-Recovery.md#athena-from-its-dumps). The OpenTofu state matters most: Phase 6 plans against it.
8. **DNS records:** the zone file in git is only a seed. The static records of `hughboi.cc` are `network/dns/hughboi.cc.tsv`; apply them with the Semaphore template `dns-records` (it runs `scripts/dns-records.sh --apply` on Athena).

**Verify:** `dig @10.10.10.8 athena.hughboi.cc` answers `10.10.10.8`; Gitea at
`http://10.10.10.8:3000` shows the repo; a Semaphore template (e.g. `audit-users`) runs green;
`sops -d` of any `.env.sops` works on Athena.

---
## Phase 6 — OpenTofu: the template and the VMs

**Why:** new Ubuntu VMs are copies of one template (VM 9026, Ubuntu 26.04 cloud image), and every VM on pve-srv-1 is described in OpenTofu: `opentofu/vms` (the template, the runner and monitor VMs it clones, and dock-prod and the Tailscale gateway, imported), and `opentofu/bootstrap` for Athena (Phase 5).

**You need:** Phase 5 (the state of `opentofu/vms` is in Postgres on Athena, [opentofu/README.md](../opentofu/README.md#state)), OpenTofu, `sops` and the age key on the Mac.

**Do:**

1. **The API token** (role `Tofu`, user `tofu@pve`, token `vms`, written encrypted to `opentofu/vms/proxmox.sops.yaml`; it also lets the storage `local` take uploaded cloud images). From the repo root:
   ```sh
   scripts/pve-tofu-token.sh --apply vms
   ```
   Commit `opentofu/vms/proxmox.sops.yaml` if it changed.
2. **Plan** ([opentofu/vms/README.md](../opentofu/vms/README.md)). If Athena was built fresh in Phase 5, its `tofu-state` database must have been restored from the dump first; with an empty database the plan believes nothing exists. From the repo root:
   ```sh
   scripts/tofu.sh vms
   ```
   On a rebuilt pve-srv-1 the plan creates the template (it uploads Ubuntu's current cloud image) and the cloned VMs (runner, monitor). The imported VMs (dock-prod, the Tailscale gateway) come back from PBS (Phases 7 and 8), not from OpenTofu: their resources refuse to be created or destroyed by a plan.
3. `scripts/tofu.sh vms apply` only if the plan shows what you want.
4. **The runner and the monitor.** The runner: `ubuntu/setup-runner` (`-l runner`), then its service from `apps/docker/gitea-runner`. The monitor: restore VM 112 from PBS to get its data (Prometheus, Grafana, Alertmanager silences, Loki) back, or build it with `ubuntu/setup-monitor` (`-l monitor`; this also puts the firewall in front of its ports) and let deploy-on-merge start `apps/docker/monitoring`.

**Verify:** in the UI, VM 9026 shows on pve-srv-1 with the template icon; `scripts/tofu.sh bootstrap` and `scripts/tofu.sh vms` both say no changes.

---

## Phase 7 — dock-prod: Traefik and apps

**Why:** dock-prod runs everything people use, behind Traefik, the reverse proxy for
`*.hughboi.cc` (the monitoring it fronts lives on the monitor VM, Phase 6).

**You need:** Phases 5 and 6 (dock-prod resolves through BIND9 and deploys through Semaphore; its logs and metrics go to the monitor), TrueNAS
NFS (Phase 4), the GPU passthrough (Phase 2).

**Do — restore (recommended today):** UI → **pve-srv-1 → pbs → Backups** → newest `vm/110` →
**Restore**, then start it. dock-prod has no cloud-init, so its keys, name and network come back
unchanged.

**Do — fresh build** (never done end to end yet; making dock-prod rebuildable from the template is
[Roadmap Phase 3](Roadmap.md#phase-3-docker-down-to-its-essentials)):

1. A VM from template 9026 with two network cards (`10.10.10.10`, and `10.10.40.10` on VLAN 40, MTU 9000) and the Arc A380 passed through (`qm set 110 --hostpci0 0000:2d:00`, root only). The running dock-prod is in `opentofu/vms/imported.tf`: a rebuild means a new cloned entry in `vms` with its size and NICs.
2. Base setup, each with `-l dock-prod` (from Semaphore now, or the laptop):
   `docker/install-docker.yaml -e my_hosts=dock-prod`, `docker/daemon-config`, `ubuntu/dns-client`,
   `ubuntu/ssh-baseline`, `docker/repo-sync`.
3. NFS mounts in `/etc/fstab`, always with `_netdev,nofail,hard`:
   [NFS-Client-Mounts](4-storage/TrueNAS/NFS-Client-Mounts.md). Check `mount | grep nfs` before
   starting any app.
4. Deploy the services **in the order in** [6-docker: dock-prod](6-docker/index.md#dock-prod--production-services)
   (Traefik, alloy-dock-prod, AdGuard, ntfy, Vaultwarden, Pocket ID, …) with Semaphore's
   `sops-deploy` template (`service=<name>`, Limit `dock-prod`).

> [!NOTE] TODO(owner): For a fresh dock-prod, no playbook clones the repo to `~/homelab` (`repo-sync` only fast-forwards an existing checkout). What's the intended step? (The Loki Docker log driver this note also asked about is retired: Alloy reads the capped `json-file` logs.)

**Then, either way:**

- **Proxmox login with Pocket ID** (needs Pocket ID running): the `proxmox/sso` playbook (template `proxmox-sso`) from the Mac sets the `Pocket` realm on pve-srv-1 and on the mini-PC cluster in one run and copies your user and its permissions to the cluster. On a host built from nothing the realm does not exist on pve-srv-1 either: create it there once in the UI (*Datacenter → Permissions → Realms → Add → OpenID Connect*: realm `Pocket`, issuer `https://pocket.hughboi.cc`, username claim `username`, autocreate users, default realm) and give your user `PVEAdmin` on `/`; the script supplies the client ID and secret and does the cluster.
- **Alerts:** the central Alertmanager runs in `monitoring` on the monitor VM ([6-docker: monitor](6-docker/index.md#monitor--central-monitoring)). Check the healthchecks.io dead man's switch shows *up*, and put the Proxmox and PBS notification targets (ntfy + Discord) back with `ansible-playbook playbooks/proxmox/notifications/main.yaml` (Semaphore template `proxmox-notifications`). On a rebuilt pve-srv-1 add the Discord target's secrets once in the UI first: [Notifications.md](Notifications.md#proxmox-ve-and-pbs-in-git).
- **Deploys:** from now on a merged PR deploys itself ([Deploy on merge](6-docker/Deploy-On-Merge.md)).

**Verify:** `https://traefik.hughboi.cc` loads with a valid certificate; `docker ps` on dock-prod
shows no container restarting; a test ntfy message arrives on your phone; Grafana's uptime checks
are green; healthchecks.io shows the Watchdog check *up*.

---

## Phase 8 — Remote access: the Tailscale gateway

**Why:** reach the lab from outside the house (WireGuard on the UXG is the fallback).

**You need:** Phase 1 (VLAN 80).

**Do:** restore VM 1000 from PBS (it's in the weekly job), or build it fresh: an Ubuntu VM on VLAN 80 with the static address `10.10.80.10` and your SSH key, then two playbooks and one script. Background: [5-security/Tailscale](5-security/Tailscale.md).

```sh
cd ansible
ansible-playbook playbooks/ubuntu/ssh-baseline/main.yaml -l tailscale-gateway
TS_AUTHKEY=tskey-auth-... ansible-playbook playbooks/ubuntu/tailscale-gateway/main.yaml   # a one-off key tagged tag:gateway; only a new VM needs it
cd .. && scripts/tailscale-devices.sh --apply tailscale-gateway                            # tag, key expiry off, routes approved
```

The routes it advertises are the third column of its line in `network/tailscale/devices.tsv`. The Tailscale side of a new tailnet (access policy, DNS settings) is `scripts/tailscale-policy.sh --apply` and `scripts/tailscale-dns.sh --apply`.

The VM as it runs today (`qm config 1000`, 2026-11-29): Ubuntu 22.04, 2 cores (`host`), 2 GB memory without ballooning, a 15 GB disk on `local-lvm` (`scsi0`, discard, iothread, controller `virtio-scsi-single`), one `virtio` network card on `vmbr1` with VLAN tag 80, the Proxmox firewall flag on and the fixed MAC `BC:24:11:A6:AA:B1`, start at boot first of all VMs (`startup order=1,up=10,down=60`). Inside the VM the card is `ens18` on DHCP; its address `10.10.80.10` is a fixed lease for that MAC, set by hand in UniFi ([MAC Reservations](1-networking/Unifi/Assignments/MAC%20Reservations.md); `network/unifi/clients.tsv` only carries the name), so a rebuilt VM must get the same MAC.

> [!NOTE]
> Until 2026-11-29 the card was the emulated `rtl8139` model (the default when the VM was made by hand), which limited all remote traffic to roughly 100 Mbit/s. Changed with `qm set 1000 --net0 virtio=BC:24:11:A6:AA:B1,bridge=vmbr1,firewall=1,tag=80` and a reboot of the VM; the name inside Ubuntu stayed `ens18`.

**Verify:** with the laptop on Tailscale and off the home Wi-Fi, `https://10.10.10.1:8006` loads.

---

## Phase 9 — Talos Kubernetes (mini PCs)

**Why:** the Kubernetes cluster where apps are tried before they move off Docker.

**You need:** Phases 3, 5, 6 and 7 (the mini-PC Proxmox cluster; BIND9, Gitea for Argo CD and the OpenTofu state on Athena; the central Alertmanager on the monitor; Traefik on dock-prod), the Talos tools and the age key.

**Do:** `opentofu/talos` with `scripts/tofu.sh talos` (VMs + Talos, [README](../opentofu/talos/README.md)) →
`talos/lab/scripts/bootstrap.sh` (Cilium) → `apps/kubernetes/talos/deploy.sh` (Argo CD) →
`talos/lab/scripts/verify.sh`. Background in [9-talos](9-talos/index.md). After a loss, use the fast path in
[13 · Disaster recovery, "The whole cluster is gone"](9-talos/13-Rebuild-DR.md#the-whole-cluster-is-gone-the-host-is-fine):
OpenTofu (6 VMs 901-906) → Talos → Cilium → **Longhorn, and restore the volumes before Argo CD** →
Argo CD, which then deploys the rest from `apps/kubernetes/talos/`.

Where the data comes from today: since 2026-11-30 the six VMs are backed up whole to PBS every day (job `talos-nodes`, namespace `talos`, Longhorn disks included), and the cluster's own backups to TrueNAS (Longhorn `backup-daily`, the etcd CronJob) are paused until the 40 TB pool exists. So a restore of the VMs from PBS is the way to get volume data back for now ([Backup-Recovery.md](Backup-Recovery.md#pbs-vm-backups)); a rebuild from git gives an empty cluster, and Longhorn backups on TrueNAS are no newer than 2026-11-28.

**Verify:** `kubectl get nodes` shows 6 `Ready`; Argo CD shows every app *Synced* and *Healthy*; the cluster's alerts arrive at the central Alertmanager (the cluster runs a second Alertmanager with the same config, as an HA pair: [Notifications.md](Notifications.md)).

---

## Phase 10 — Talos on the mini PCs (done: it is Phase 9)

**Why:** a Talos cluster spread over three hosts survives losing one of them.

Done: the cluster of Phase 9 is this one. It moved from pve-srv-1 to the mini PCs on 2026-10-25 and has run one control plane VM and one worker VM per mini PC (6 VMs, built from git with `opentofu/talos`) since 2026-11-07. There is no second cluster and nothing more to build here. The design notes are in [Roadmap Phase 2](Roadmap.md#phase-2-the-mini-pc-cluster-pve-srv-234); a rebuild is planned for December 2026 (the VM IDs become 351-353 and 361-363).

---

## Phase 11 — Prove the backups

**Why:** a backup you've never restored is only a hope.

**Do:** the drill in [Backup-Recovery.md](Backup-Recovery.md#the-drill): restore one VM from PBS to a
spare VM ID, one Longhorn volume, one restic file. Then read its *known gaps*: no off-site copy, and the weekly automatic drill only restores and boots Athena.

**Verify:** each restore boots or opens, and the temporary copies are deleted.

---

## Done: where things are

| Service | Address |
|---|---|
| Proxmox | `https://pve-srv-1.hughboi.cc` to `https://pve-srv-4.hughboi.cc` (port 443 is forwarded to 8006; `https://10.10.10.1:8006` and `.2`-`.4` still work, with a certificate warning and without Pocket ID login) |
| TrueNAS | `10.10.10.5` (web UI) |
| PBS | `https://10.10.10.6:8007` or `https://pbs.hughboi.cc` |
| Gitea | `https://gitea.hughboi.cc` (fallback `http://10.10.10.8:3000`) |
| Semaphore | `https://semaphore.hughboi.cc` (fallback `http://10.10.10.8:3001`) |
| Traefik / apps | `https://<app>.hughboi.cc`, served from `10.10.10.10` |
| UniFi controller | `https://10.10.10.10:8443` |
| Talos lab | `kubectl get nodes`; apps on `*.talos.hughboi.cc` |

Open work after a rebuild is tracked in [Roadmap.md](Roadmap.md) and [Next.md](../Next.md).
