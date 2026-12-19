# Ubuntu VMs on pve-srv-1, cloned from the 26.04 cloud-init template (template.tf) and set up at first boot by
# cloud-init (name, address, DNS, user hughboi with the keys in variables.tf). Everything inside the
# VM after that is the playbooks' job (README: "After the VM is up").
resource "proxmox_virtual_environment_vm" "vm" {
  for_each  = var.vms
  node_name = var.pve_node
  vm_id     = each.value.vmid
  name      = each.key
  tags      = ["ubuntu", "tofu"]

  clone {
    vm_id = proxmox_virtual_environment_vm.ubuntu_template.vm_id # template.tf
    full  = true
  }

  on_boot = each.value.on_boot
  started = true
  # No guest agent in a fresh cloud image: on destroy, stop instead of waiting for a clean shutdown.
  # The agent is installed by the playbooks; enabling it here would make every apply wait for it.
  stop_on_destroy = true
  agent {
    enabled = false
  }
  # No startup {} block: setting the start order needs Sys.Modify on /, which this token does not
  # have. Start order is the vm-startup-order playbook's job (host_vars/pve-srv-1.yaml).

  operating_system {
    type = "l26"
  }
  # The cloud image prints its console on the serial port (the template has serial0 as display).
  serial_device {}
  vga {
    type = "serial0"
  }
  cpu {
    cores = each.value.cores
    type  = "host"
  }
  memory {
    dedicated = each.value.memory
    floating  = 0
  }

  scsi_hardware = "virtio-scsi-single"
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = each.value.disk
    discard      = "on"
    iothread     = true
    file_format  = "raw"
  }

  # The data disk, where a VM has one (data_disk > 0). discard on: space freed inside the VM goes
  # back to the thin pool.
  dynamic "disk" {
    for_each = each.value.data_disk > 0 ? [each.value.data_disk] : []
    content {
      datastore_id = var.datastore
      interface    = "scsi1"
      size         = disk.value
      discard      = "on"
      iothread     = true
      file_format  = "raw"
    }
  }

  # Management (VLAN 10 is untagged on vmbr1, as for Athena and dock-prod), or the VM's own VLAN.
  network_device {
    bridge      = "vmbr1"
    mac_address = each.value.mac
    mtu         = 1500
    vlan_id     = each.value.vlan > 0 ? each.value.vlan : null
  }
  # Storage (VLAN 40), where a VM has a storage address: NFS to TrueNAS. No gateway on this side.
  dynamic "network_device" {
    for_each = each.value.storage_ip != "" ? [1] : []
    content {
      bridge      = "vmbr1"
      mac_address = each.value.storage_mac
      vlan_id     = 40
      mtu         = 9000
    }
  }

  initialization {
    datastore_id = var.datastore
    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = each.value.gateway
      }
    }
    dynamic "ip_config" {
      for_each = each.value.storage_ip != "" ? [each.value.storage_ip] : []
      content {
        ipv4 {
          address = "${ip_config.value}/24"
        }
      }
    }
    dns {
      # BIND on Athena, like every server (docs/1-networking/DNS-Design.md); torrent: Quad9, its network's.
      servers = each.value.dns
      domain  = "hughboi.cc"
    }
    user_account {
      username = "hughboi"
      keys     = var.ssh_keys
    }
  }

  lifecycle {
    # cloud-init runs once; a later change to these should not rebuild a running VM.
    ignore_changes = [initialization, clone]
  }
}
