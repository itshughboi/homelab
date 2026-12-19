---
tags: [area/ansible, type/manual]
---

# Ansible by hand

Last checked against the automation: 2026-12-08. Today none of this is needed: Semaphore on Athena has Ansible and its key, the Mac runs playbooks with its own key, and new VMs get their keys from OpenTofu ([README.md](README.md)). These are the steps for a machine without that pipeline.

## Install Ansible (Ubuntu)

```sh
sudo apt update
```

```sh
sudo apt install software-properties-common -y
```

```sh
sudo add-apt-repository --yes --update ppa:ansible/ansible
```

```sh
sudo apt install ansible -y
```

Check it, and note the "config file" path in the output (it should be this repo's `ansible/ansible.cfg` when run from `ansible/`):

```sh
cd <your clone of homelab>/ansible
```

```sh
ansible --version
```

## An SSH key for Ansible

1. Make a key without a passphrase, so runs can be automated:

```sh
ssh-keygen -t ed25519 -C "ansible" -f ~/.ssh/ansible
```

```sh
chmod 600 ~/.ssh/ansible
```

2. On each target host, make sure key login is on and password login off, in `/etc/ssh/sshd_config` (on a host managed here, `ubuntu/ssh-baseline` sets this):

```text
PubkeyAuthentication yes
PasswordAuthentication no
```

```sh
sudo systemctl restart ssh
```

3. Copy the key to the host. This needs password login still on, so do it before step 2, or from a console:

```sh
ssh-copy-id -i ~/.ssh/ansible.pub hughboi@<host-ip>
```

4. Test every host with that key. The first connection to a host may fail on its host key: SSH to it once by hand, accept the key, then run this again.

```sh
cd <your clone of homelab>/ansible
```

```sh
ansible all -m ping -e ansible_ssh_private_key_file=~/.ssh/ansible
```

The inventory's defaults, for reference (`inventories/hosts.ini`):

```ini
[all:vars]
ansible_user=hughboi
ansible_become=yes
ansible_become_method=sudo
ansible_ssh_private_key_file=~/.ssh/homelab-athena_id_ed25519
```
