# Talos cluster on the mini-PC Proxmox cluster (VLAN 30). One source of truth with the scripts:
# nodes from ../../talos/lab/nodes.txt, machine config from ../../talos/lab/patches + nodes/,
# cluster secrets imported from ../../talos/lab/secrets.sops.yaml (README: "Build").

locals {
  lab = "${path.module}/../../talos/lab"

  # nodes.txt: name role ip mac vmid pve_host [storage_ip storage_mac]
  node_lines = [for l in split("\n", file("${local.lab}/nodes.txt")) : split(" ", trimspace(replace(l, "/\\s+/", " ")))
  if length(trimspace(l)) > 0 && !startswith(trimspace(l), "#")]
  nodes = { for f in local.node_lines : f[0] => {
    role = f[1], ip = f[2], mac = upper(f[3]), vmid = tonumber(f[4]), pve_node = var.pve_nodes[f[5]], storage_mac = length(f) > 7 ? upper(f[7]) : null
  } }

  talos_version = regex("TALOS_VERSION=\"(v[0-9.]+)\"", file("${local.lab}/env.sh"))[0]
  cluster_name  = regex("CLUSTER_NAME=\"([^\"]+)\"", file("${local.lab}/env.sh"))[0]
  vip           = regex("VIP=\"([0-9.]+)\"", file("${local.lab}/env.sh"))[0]
  schematic_id  = regex("SCHEMATIC=\"([0-9a-f]+)\"", file("${local.lab}/env.sh"))[0]
  hosts         = toset([for n in local.nodes : n.pve_node])
}

# The Talos "nocloud" ISO: boots into maintenance mode and takes its static IP from the Proxmox
# cloud-init drive, so VLAN 30 needs no DHCP. Same schematic (extensions) as the installer image.
resource "proxmox_download_file" "talos_iso" {
  for_each     = local.hosts
  node_name    = each.value
  datastore_id = var.iso_datastore
  content_type = "iso"
  file_name    = "talos-${local.talos_version}-${substr(local.schematic_id, 0, 8)}-nocloud.iso"
  url          = "https://factory.talos.dev/image/${local.schematic_id}/${local.talos_version}/nocloud-amd64.iso"
  overwrite    = false

  # Keep the ISO the VMs were built from (Audit-2026-12-09 P-14). Its name and address follow the
  # Talos version, so without this a version bump in env.sh replaces it: OpenTofu deletes the old
  # file, which every VM still has in its CD drive (ide3, ignored below), and Proxmox then refuses
  # to cold-start them. The ISO only boots a new, empty VM into maintenance mode; the version a
  # node runs comes from the installer image in its machine config, so an older ISO is fine. For a
  # fresh ISO (a rebuild, new extensions): tofu apply -replace='proxmox_download_file.talos_iso["<host>"]'.
  lifecycle {
    ignore_changes = [file_name, url]
  }
}

resource "proxmox_virtual_environment_vm" "node" {
  for_each  = local.nodes
  node_name = each.value.pve_node
  vm_id     = each.value.vmid
  name      = "talos-${each.key}"
  tags      = ["talos", "terraform", each.value.role]

  machine       = "q35"
  bios          = "ovmf"
  scsi_hardware = "virtio-scsi-single"
  on_boot       = true
  started       = true
  # Control planes first, workers 30 s later; shutdown in reverse (workers first).
  startup {
    order      = each.value.role == "controlplane" ? 1 : 2
    up_delay   = 30
    down_delay = 120
  }

  cpu {
    cores = var.sizes[each.value.role].cores
    type  = "host"
  }
  memory {
    dedicated = lookup(var.worker_memory_override, each.key, var.sizes[each.value.role].memory)
    floating  = 0 # no ballooning: Talos/Kubernetes plan with what they see
  }
  agent {
    enabled = true # qemu-guest-agent extension in the schematic
  }

  efi_disk {
    datastore_id      = var.datastore
    type              = "4m"
    pre_enrolled_keys = false
  }
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    size         = var.sizes[each.value.role].os_disk
    discard      = "on"
    ssd          = true
    iothread     = true
    file_format  = "raw"
  }
  dynamic "disk" {
    for_each = var.sizes[each.value.role].data_disk > 0 ? [1] : []
    content {
      datastore_id = var.datastore
      interface    = "scsi1"
      size         = var.sizes[each.value.role].data_disk
      discard      = "on"
      ssd          = true
      iothread     = true
      file_format  = "raw"
    }
  }
  cdrom {
    interface = "ide3"
    file_id   = proxmox_download_file.talos_iso[each.value.pve_node].id
  }
  boot_order = ["scsi0", "ide3"]

  network_device {
    bridge      = var.bridge
    vlan_id     = var.vlan
    mac_address = each.value.mac
    model       = "virtio"
  }
  # Second NIC on VLAN 40 (Storage) for TrueNAS NFS only; its address is in the node's patch
  # (talos/lab/nodes/<name>.yaml, net1). Added to running VMs without a reboot (NIC hotplug).
  dynamic "network_device" {
    for_each = each.value.storage_mac == null ? [] : [each.value.storage_mac]
    content {
      bridge      = var.bridge
      vlan_id     = var.storage_vlan
      mac_address = network_device.value
      model       = "virtio"
    }
  }

  # Cloud-init (NoCloud) only carries the network for maintenance mode; the real config comes
  # from talos_machine_configuration_apply below.
  initialization {
    datastore_id = var.datastore
    interface    = "ide2"
    ip_config {
      ipv4 {
        address = "${each.value.ip}/24"
        gateway = var.gateway
      }
    }
    dns {
      servers = var.dns
    }
  }

  operating_system {
    type = "l26"
  }

  lifecycle {
    # After install Talos boots from disk; don't fight over the CD-ROM or cloud-init later.
    ignore_changes = [cdrom, initialization]
  }
}
