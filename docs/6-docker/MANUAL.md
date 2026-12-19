---
tags: [area/docker, type/manual]
reviewed: 2026-12-18
---

# Docker by hand

Checked 2026-12-18. The VMs built here get Docker from their setup playbook, through `ansible/playbooks/ubuntu/vm-base` (the older `docker/install-docker.yaml` uses `apt-key`, which Ubuntu 26.04 no longer has). These are the same steps for a host without that. The services and their hosts: [index.md](index.md).

### Docker Installation
1. Set up Docker's apt repository
```sh
# Add Docker's official GPG key:
sudo apt-get update
sudo apt-get install ca-certificates curl
sudo install -m 0755 -d /etc/apt/keyrings
sudo curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
sudo chmod a+r /etc/apt/keyrings/docker.asc

# Add the repository to Apt sources:
echo \
  "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu \
  $(. /etc/os-release && echo "${UBUNTU_CODENAME:-$VERSION_CODENAME}") stable" | \
  sudo tee /etc/apt/sources.list.d/docker.list > /dev/null
sudo apt-get update
```
2. Install the Docker packages
```sh
sudo apt-get install docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
```
3. Verify successful install
```sh
sudo systemctl status docker
```
