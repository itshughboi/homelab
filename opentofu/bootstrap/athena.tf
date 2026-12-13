# Athena (VM 108): BIND9, Gitea, Semaphore, and the database that holds the other folders' state.
# Moved here from ../vms on 2026-12-08: this import adopted it (the VM was not touched), and the
# removed block in ../vms/imported.tf dropped it from that folder's state. Keep the import: after a
# rebuild of this folder's state from scratch it adopts Athena again.
import {
  to = proxmox_virtual_environment_vm.athena
  id = "pve-srv-1/108"
}

# Built by hand long ago, so prevent_destroy: OpenTofu can change its size and options but never
# rebuild it; a rebuild is a restore from PBS. reboot_after_update = false: a change that needs a
# restart is left pending in Proxmox until the next stop + start.
# Left to other tools (ignore_changes): startup (the proxmox/vm-startup-order playbook) and
# initialization (Athena's cloud-init ran once, at its first boot).
resource "proxmox_virtual_environment_vm" "athena" {
  node_name           = var.pve_node
  vm_id               = 108
  name                = "athena"
  on_boot             = true
  started             = true
  reboot_after_update = false

  agent {
    enabled = true
  }
  cpu {
    cores = 2
    type  = "host"
  }
  memory {
    dedicated = 6144
    floating  = 0
  }
  serial_device {}
  vga {
    type = "serial0"
  }

  scsi_hardware = "virtio-scsi-pci"
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = 49 # 51100M live (49.9 GiB); the provider counts whole GiB. Growing it means a stop + start
    discard      = "on"
    ssd          = true
    file_format  = "raw"
  }

  network_device {
    bridge      = "vmbr1"
    mac_address = "BC:24:11:8D:65:48"
    mtu         = 1500
    firewall    = false
  }

  initialization {
    datastore_id = var.datastore
    interface    = "ide2"
    ip_config {
      ipv4 {
        address = "dhcp"
      }
    }
  }

  # operating_system: Athena never had an OS type set; the provider would remove the empty setting on
  # every plan.
  lifecycle {
    prevent_destroy = true
    ignore_changes  = [startup, initialization, operating_system]
  }
}
