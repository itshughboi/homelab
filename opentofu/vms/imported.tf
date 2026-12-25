# The VMs on pve-srv-1 that were built by hand before this folder existed (Athena: ../bootstrap),
# taken over by OpenTofu on 2026-12-07 with the import blocks below (the first apply adopted them;
# nothing was created). Each resource describes the VM as it runs (qm config), so a plan shows only
# real differences.
#
# Unlike the VMs in main.tf these are not clones: their OS was installed long ago, so OpenTofu can
# change their size, network and options but could never rebuild one. prevent_destroy stops a plan
# from ever replacing or destroying them; a rebuild is a restore from PBS.
#
# Left to other tools, on purpose (ignore_changes):
#   - startup: the start order needs Sys.Modify on /, which this token does not have; it is set by
#     the proxmox/vm-startup-order playbook (ansible/inventories/host_vars/pve-srv-1.yaml).
#   - hostpci (dock-prod's Arc A380): PCI passthrough is root@pam only, set once with qm set.
# reboot_after_update = false: a change that needs a restart (memory, CPU) is left pending in
# Proxmox, and the VM picks it up at the next full stop + start, at a time you choose.
# Not described (the provider doesn't track them, so they'd show as a change on every plan): the
# empty CD drive (ide2 none) on dock-prod and tailscale-gateway, and tailscale-gateway's guest agent
# setting (off).

import {
  to = proxmox_virtual_environment_vm.dock_prod
  id = "pve-srv-1/110"
}

import {
  to = proxmox_virtual_environment_vm.tailscale_gateway
  id = "pve-srv-1/1000"
}

# Athena moved to ../bootstrap (2026-12-08): it runs the database that holds this folder's state, so
# it can't be managed from that state. This block drops it from this folder's state without touching
# the VM; ../bootstrap adopted it with an import block. Keep it: a fresh state never had Athena, and
# then it does nothing.
removed {
  from = proxmox_virtual_environment_vm.athena
  lifecycle {
    destroy = false
  }
}

# dock-prod: Traefik and every user-facing service. Installed by hand from the Ubuntu ISO.
# 12 GB fixed, no ballooning. It was 24 GB (2026-12-07: with ballooning it was squeezed to ~14 GB and
# lived in swap), sized for everything it ran then. Since then Prometheus, UniFi and most apps left
# for their own VMs and for Talos: over the 30 days to 2026-12-14 the containers that stay peaked at
# 5.2 GiB together (Prometheus, cAdvisor working set), in a month without a large Immich job. 12 GB
# leaves room for two Immich stacks scanning at once; look again after one before going lower.
# 2026-12-24: 16 GB (was 12) for Immich v4's large search model (about 4 GB) on top of that; pve-srv-1 has 96 GB with about 13 GB free, so not more.
# Applying a memory change leaves it pending: stop and start dock-prod at a quiet time.
# net1 is on VLAN 10 live, not on the storage VLAN 40 the docs describe for NFS: kept as it is here
# (changing it would cut whatever uses it); docs/4-storage/TrueNAS/README.md has the open item.
resource "proxmox_virtual_environment_vm" "dock_prod" {
  node_name           = var.pve_node
  vm_id               = 110
  name                = "dock-prod"
  on_boot             = true
  started             = true
  reboot_after_update = false

  agent {
    enabled = true
  }
  operating_system {
    type = "l26"
  }
  cpu {
    cores = 8
    type  = "host"
  }
  memory {
    dedicated = 16384
    floating  = 0
  }

  boot_order    = ["scsi0", "ide2", "net0"]
  scsi_hardware = "virtio-scsi-single"
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = 600
    discard      = "on"
    iothread     = true
    ssd          = true
    file_format  = "raw"
  }

  network_device {
    bridge      = "vmbr1"
    mac_address = "BC:24:11:7B:A0:62"
    mtu         = 1500
    firewall    = true
  }
  network_device {
    bridge      = "vmbr1"
    mac_address = "BC:24:11:2F:9F:4A"
    vlan_id     = 10
    firewall    = false
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [startup, hostpci]
  }
}

# The Tailscale subnet router, on its own VLAN (80). Installed by hand.
resource "proxmox_virtual_environment_vm" "tailscale_gateway" {
  node_name           = var.pve_node
  vm_id               = 1000
  name                = "tailscale-gateway"
  on_boot             = true
  started             = true
  reboot_after_update = false

  operating_system {
    type = "l26"
  }
  cpu {
    cores = 2
    type  = "host"
  }
  memory {
    dedicated = 2048
    floating  = 0
  }

  boot_order    = ["scsi0", "ide2", "net0"]
  scsi_hardware = "virtio-scsi-single"
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = 15
    discard      = "on"
    iothread     = true
    file_format  = "raw"
  }

  network_device {
    bridge      = "vmbr1"
    mac_address = "BC:24:11:A6:AA:B1"
    vlan_id     = 80
    firewall    = true
  }

  lifecycle {
    prevent_destroy = true
    ignore_changes  = [startup]
  }
}
