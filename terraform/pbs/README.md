# terraform/pbs: Proxmox Backup Server from code

Builds a PBS VM on pve-srv-1 and installs it unattended. Run with **OpenTofu** (`tofu`); this workspace was never run with Terraform. Status 2026-11-29: written, **not applied yet**. The first target is the throwaway VM `pbs-test` (VM 206, `10.10.10.206`, above the DHCP pool); the real PBS (VM 106) is still the hand-built one described in [docs/4-storage/PBS](../../docs/4-storage/PBS/README.md). Plan and progress: Gitea issue #337.

| Part | Where | What it does |
|---|---|---|
| The VM | this folder | CPU, memory, OS disk, network cards, the installer CD, a fixed MAC |
| The install | `bootstrap/answers/<name>.toml`, served by `bootstrap/answer-server` | hostname, address, disk, root password hash, SSH keys |
| The configuration | playbooks (SSH baseline today; repository, NFS datastore, jobs and users come next) | everything inside PBS |

## Build

1. **API token, once.** From the Mac, in the repo root:

   ```sh
   scripts/pve-tofu-token.sh --apply
   ```

   It creates the user `tofu@pve`, the role `Tofu` and the token `tofu@pve!pbs` on pve-srv-1 and writes `terraform/pbs/proxmox.sops.yaml` (encrypted). Commit that file.

2. **Installer ISO, once per PBS version.** On pve-srv-1. Find the newest ISO, download it, and prepare it so the installer asks the answer server instead of a person:

   ```sh
   curl -s https://enterprise.proxmox.com/iso/ | grep -o 'proxmox-backup-server_[0-9.-]*\.iso' | sort -uV | tail -1
   wget -P /var/lib/vz/template/iso https://enterprise.proxmox.com/iso/<the name printed above>
   proxmox-auto-install-assistant prepare-iso /var/lib/vz/template/iso/<that name> \
     --fetch-from http --url http://10.10.10.1:8000/answer \
     --output /var/lib/vz/template/iso/pbs-auto-http.iso
   ```

   The 3.3-1 ISO that is already there is too old for the answer files in this repo (their key names are the current installer's).

3. **Answer server on, for the install only.** On pve-srv-1 (the checkout must contain this VM's answer file and MAC, so pull first):

   ```sh
   cd /root/homelab && git pull --ff-only
   proxmox-auto-install-assistant validate-answer bootstrap/answers/pbs-test.toml
   systemctl start proxmox-answers && curl -s http://10.10.10.1:8000/healthz
   ```

4. **Create the VM.** From the Mac:

   ```sh
   cd terraform/pbs
   tofu init
   tofu plan     # expect: 1 to add, nothing else
   tofu apply
   ```

   The VM boots the installer by itself. Watch it in the Proxmox console if you like; after about five minutes it reboots into PBS.

5. **Check, then turn the answer server off.**

   ```sh
   ssh -i ~/.ssh/homelab-mac_id_ed25519 root@10.10.10.206 'hostname; proxmox-backup-manager versions | head -1'
   ssh -i ~/.ssh/homelab-mac_id_ed25519 root@10.10.10.1 systemctl stop proxmox-answers
   ```

6. **Save the state** (below) and commit it together with `.terraform.lock.hcl`.

Throw the test VM away with `tofu destroy`; build it again with `tofu apply` (answer server on).

## State

Same pattern as `../talos`: the real state stays on the Mac (git-ignored), an encrypted copy goes into git after every apply.

```sh
sops -e --input-type json --output-type json --filename-override terraform.tfstate.sops.json terraform.tfstate > terraform.tfstate.sops.json   # save
sops -d terraform.tfstate.sops.json > terraform.tfstate && chmod 600 terraform.tfstate        # restore
```

`--filename-override` is needed: SOPS picks the keys by file name, and the rule in `.sops.yaml` matches `*.sops.json`, not `terraform.tfstate`. Without it SOPS says "no matching creation rules found" and the redirect leaves an empty file (2026-11-29).

## The real PBS later

Add an entry to `vms` in `variables.tf` and an answer file and MAC for it. Its two 8 TB disks are attached on pve-srv-1 after the install (`qm set <id> --scsi1 /dev/disk/by-id/...`, [PBS README § 2](../../docs/4-storage/PBS/README.md)): the token is not allowed to pass raw disks through, and `ignore_changes = [disk]` keeps a later apply from removing them.

## Not covered yet

- Start order on host boot: not set here on purpose (Proxmox demands `Sys.Modify` on `/` for it, found on the first apply, 2026-11-29). Add the VM to `startup_order` in `ansible/inventories/host_vars/pve-srv-1.yaml` and run the `proxmox/vm-startup-order` playbook.

- CI does not check this folder (the CI job runs Terraform 1.9 on `proxmox` and `talos`; it moves to OpenTofu with the migration issue).
- The Storage card's address (`10.10.40.206/24`, MTU 9000) is not set by the installer; the configuration playbook will do it.
