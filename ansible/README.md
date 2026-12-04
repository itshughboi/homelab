# Ansible

> [!IMPORTANT] Single inventory — `ansible/inventories/hosts.ini`
> **All playbooks and Semaphore templates use one shared inventory:
> `ansible/inventories/hosts.ini`.** Per-playbook `inventory.yaml` files were
> removed — do not re-create them. If a playbook targets a group name
> (`docker`, `proxmox`, `proxmox_primary`, `backup_servers`, `iperf_clients`, etc.), that group
> is defined in `hosts.ini` (many as `:children` aliases). Per-node vars (e.g.
> Proxmox NIC/bridge for network-setup) live in `inventories/host_vars/`.
> Add hosts/groups there, not in scattered files.
>
> **Shared variables** (ntfy topic, DNS server, domain) are in
> `inventories/group_vars/all.yaml`. Don't redefine them in a playbook's `vars:`: play vars beat
> inventory vars, so a copy silently wins (that's how the Vaultwarden topic leaked onto every
> dock-prod run until 2026-10-22).
>
> **Index of every playbook** (what it does, which hosts, safe or not, last tested):
> [`playbooks/README.md`](playbooks/README.md). Retired ones: `playbooks/_sunset/`.
>
> Some playbooks intentionally target multiple hosts in a group (e.g. `docker` =
> dock-prod + athena). Use the Semaphore template's **Limit** field (or `-l` on
> the CLI) to scope a run to one host. `sops-deploy` and `compose-control`
> fail-fast if not limited to a single host.

## Ansible VM Setup

> [!NOTE] Ansible Cloud-Init
> Create and full clone a cloud-init template
```sh
sudo apt update
sudo apt install software-properties-common -y
sudo add-apt-repository --yes --update ppa:ansible/ansible
sudo apt install ansible -y
```
1. Check successful installation. In output take note of "config file" path
```sh
ansible --version
```

### Inventory

This is a list of machines that playbooks can target. **There is one inventory:
[`ansible/inventories/hosts.ini`](inventories/hosts.ini)** — the single source of
truth (see the callout at the top of this file). It defines every host and every
group name playbooks target (`docker`, `proxmox`, `proxmox_primary`, `backup_servers`,
`iperf_clients`, etc.), many as `:children` aliases. Per-node vars live in
[`inventories/host_vars/`](inventories/host_vars/).

To see the resolved inventory:
```sh
ansible-inventory -i ansible/inventories/hosts.ini --graph
```


***


### SSH Keys
1. Create new SSH keys. Leave password empty so it can be automated. We'll need this for all other **Cloud-Init** machines
```sh
ssh-keygen -t ed25519 -C "ansible" -f ~/.ssh/ansible
ls ~/.ssh/ansible*
```
- You should see both private and public key here

2. Restrict SSH permissions
```sh
chmod 600 ~/.ssh/ansible
```

3. Enable Public Key Authentication on Remote Machines
```
sudo nano /etc/ssh/sshd_config
```
```
PubkeyAuthentication yes
PasswordAuthentication no
```
```
sudo systemctl restart sshd
```

4. Copy SSH key to remote machine. Needs password authentication enabled
```sh
cd ~/.ssh
ssh-copy-id -i ~/.ssh/ansible.pub hughboi@remote-machine-ip
```

5. Test Ansible connections with SSH key
```sh
ansible all -m ping -e ansible_ssh_private_key_file=~/.ssh/homelab-mac_id_ed25519   # from the Mac
```


The inventory already sets the user and the key, so a run does not have to name them (`inventories/hosts.ini`; the key is Semaphore's on Athena, from the Mac override it as in step 5):
```
[all:vars]
ansible_user=hughboi
ansible_become=yes
ansible_become_method=sudo
ansible_ssh_private_key_file=~/.ssh/homelab-athena_id_ed25519
```

#### Verify Inventory & SSH Keys: I may need to attempt ssh, accept the key host, get denied with public key, then try again once it's in authorized hosts
```
ansible all -m ping 
```



***



## Running a playbook

Through Semaphore, where the playbook has a task template (`semaphore/templates.json`, see [semaphore/README.md](semaphore/README.md)): `scripts/semaphore-run.sh TEMPLATE` from the repo root. Otherwise by hand from the Mac: `(cd ansible && ansible-playbook playbooks/<path>)`. Jobs on a timer are started by `.gitea/workflows/scheduled.yaml`; Semaphore itself has no schedules.

## Secrets

Playbooks don't use Ansible Vault. Secrets are SOPS-encrypted files in the repo (`*.sops*`), and
`docker/sops-deploy` decrypts them on the way to a host. How it works and how to add one:
[docs/8-gitops](../docs/8-gitops/index.md) and [scripts/README.md](../scripts/README.md).

## Overhaul 2026-10-22 (what changed and why)

- **One inventory, for real:** the leftover per-playbook inventories (ubuntu/update, core-install,
  hardening, proxmox) moved to `playbooks/_sunset/old-inventories/`; the Proxmox group vars moved
  to `inventories/group_vars/proxmox.yaml`. Groups `athena`/`pbs` renamed `mgmt`/`backup_servers`
  (they clashed with the host names; Ansible warned on every run). No inventory warnings now.
- **`ntfy_url` defined once** (`group_vars/all.yaml`) instead of in 25 playbooks. The Vaultwarden
  playbooks' n8n trigger topic is now `vaultwarden_ntfy_url` (it used to override every run on
  dock-prod).
- **Retired** (`playbooks/_sunset/`, each with a reason): RKE2, Docker Swarm, netboot.xyz, UniFi
  (configured by hand), Portainer/Traefik installers, a duplicate update playbook,
  `backup-verify` (never worked: wrong datastore, Velero/k3s checks; replaced by alerts on the
  backup metrics), `ubuntu/hardening` (its UFW default-deny would have blocked BIND and the
  exporters).
- **Fixed:** connectivity-matrix and bandwidth (used facts of hosts not in the run),
  k3s-upgrade (same), setup-athena (repo path), vaultwarden backup-validation (`--check` run),
  check-ssh-config (Proxmox root-by-key is correct; renamed sshd option).
- **New: `ubuntu/ssh-baseline`** (keys only, no X11, 4 attempts) and **applied** to dock-prod,
  Athena and pve-srv-1: dock-prod and pve-srv-1 accepted **passwords** over SSH before (Ubuntu's
  cloud-init drop-in turns it on). Checked afterwards: Mac key, Semaphore key and root-by-key on
  Proxmox all work; passwords are refused; the SSH audit reports 0 findings.
- **Tested:** every live playbook syntax-checks; reports ran for real, config playbooks ran with
  `--check` (results per playbook in the index). CI now syntax-checks all of them on every PR.
- `ansible.cfg`: quiet interpreter discovery, YAML output, SSH pipelining (faster), no retry files.

