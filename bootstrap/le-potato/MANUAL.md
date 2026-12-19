---
tags: [area/proxmox, type/manual]
reviewed: 2026-12-18
---

# Le Potato: first login by hand

Only when `prepare-sd.sh` says the image has no cloud-init. Everything after this is the playbooks again (README.md, step 3).

1. Boot the board with a screen and keyboard, or find its DHCP address in UniFi and log in over SSH with the image's default user and password (Libre Computer's download page lists them).
2. Create the user and its keys: `sudo adduser --disabled-password --gecos "" hughboi`, `sudo usermod -aG sudo hughboi`, then `echo 'hughboi ALL=(ALL) NOPASSWD:ALL' | sudo tee /etc/sudoers.d/hughboi`, and put the two `ssh-ed25519` lines from `opentofu/vms/variables.tf` into `/home/hughboi/.ssh/authorized_keys` (owner hughboi, mode 600, folder 700).
3. Set the hostname: `sudo hostnamectl set-hostname ns2`.
4. Fixed address: replace the files in `/etc/netplan/` with the content of `bootstrap/le-potato/network-config` wrapped in `network:` (indent it under that key), then `sudo netplan apply`. The SSH session drops; reconnect as `hughboi@10.10.10.9`.
5. Remove the image's default user once `hughboi` works: `sudo deluser --remove-home <default user>`.
