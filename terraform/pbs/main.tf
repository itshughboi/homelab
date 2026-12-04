# Proxmox Backup Server VMs on pve-srv-1, installed unattended.
#
# First boot: the disk is empty, so the VM falls through to the CD, the prepared PBS installer.
# It asks the answer server on pve-srv-1 for its answers (matched by the MAC below), installs to
# the disk and reboots; from then on the disk boots first. Nothing here configures PBS itself:
# that is the playbooks' job once the VM answers on SSH.
resource "proxmox_virtual_environment_vm" "pbs" {
  for_each  = var.vms
  node_name = var.pve_node
  vm_id     = each.value.vmid
  name      = each.key
  tags      = ["pbs", "tofu"]

  scsi_hardware = "virtio-scsi-single"
  on_boot       = each.value.on_boot
  started       = true
  # No guest agent in a fresh PBS: on destroy, stop the VM instead of waiting for a clean shutdown.
  stop_on_destroy = true
  boot_order      = ["scsi0", "ide2"]

  # No startup {} block: Proxmox only lets a token set a VM's start order with Sys.Modify on /
  # (it changes how the host boots), which is far more than this token should have. Start order
  # is the vm-startup-order playbook's job (ansible/inventories/host_vars/pve-srv-1.yaml).
  operating_system {
    type = "l26"
  }
  cpu {
    cores = each.value.cores
    type  = "host"
  }
  memory {
    dedicated = each.value.memory
    floating  = 0
  }

  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = each.value.os_disk
    discard      = "on"
    iothread     = true
    file_format  = "raw"
  }
  cdrom {
    file_id   = var.installer_iso
    interface = "ide2"
  }

  # Management (VLAN 10 is untagged on vmbr1, as on the existing PBS VM 106).
  network_device {
    bridge      = "vmbr1"
    mac_address = each.value.mac
    mtu         = 1500
  }
  # Storage (VLAN 40), for the NFS datastore on TrueNAS. No gateway on this side.
  dynamic "network_device" {
    for_each = each.value.data_nic ? [1] : []
    content {
      bridge   = "vmbr1"
      vlan_id  = 40
      mtu      = 9000
      firewall = true
    }
  }

  lifecycle {
    # The data disks of the real PBS are passed through by hand (qm set ... /dev/disk/by-id/...):
    # the API token may not do that, and a later apply must not remove them.
    ignore_changes = [disk]
  }
}
