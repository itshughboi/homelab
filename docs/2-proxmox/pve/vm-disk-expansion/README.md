---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Grow a VM disk

Two steps: make the virtual disk bigger in Proxmox, then let the VM's partition and filesystem use the new space. The second step is always needed: Proxmox can't change what's inside the disk.

## 1. Make the disk bigger

- **OpenTofu-managed VM** (every VM on pve-srv-1 except TrueNAS and PBS, and the Talos VMs): change the disk's `size` in its folder (`opentofu/vms`: `variables.tf` for the cloned VMs, `imported.tf` for Athena, dock-prod and tailscale-gateway), then `tofu apply` ([provisioning → OpenTofu](../../provisioning/README.md#opentofu)).
- **Any other VM:** *VM → Hardware → select the disk → Disk Action → Resize*, or on the node:
  ```sh
  qm disk resize <vmid> scsi0 +20G
  ```

Disks can only grow, never shrink.

## 2. Grow the partition and filesystem (inside the VM)

```sh
lsblk                          # find the disk (e.g. sda) and the root partition number (e.g. 1)
sudo growpart /dev/sda 1       # disk and partition number, separated by a space
sudo resize2fs /dev/sda1       # ext4 (the Ubuntu cloud image default)
```

If the root filesystem is on LVM (a hand-installed Ubuntu usually is: `lsblk` shows `ubuntu--vg-ubuntu--lv`), grow the partition as above, then:

```sh
sudo pvresize /dev/sda3
sudo lvextend -r -l +100%FREE /dev/ubuntu-vg/ubuntu-lv   # -r also grows the filesystem
```

Success looks like: `df -h /` shows the new size.
