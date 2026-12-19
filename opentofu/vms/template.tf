# The Ubuntu 26.04 cloud-init template every VM in main.tf is cloned from (VM 9026), built by
# OpenTofu since 2026-12-07 (before that by the proxmox/vm-template-refresh playbook).
#
# The image: one dated build of Ubuntu 26.04, named in ubuntu_image_base (variables.tf). Its checksum
# comes from that build's SHA256SUMS at plan time and is part of the file name. To refresh the
# template, change the date there to a newer build: the next plan shows the image and the template
# being replaced. Pinned since 2026-12-14: following release/ made the hourly drift check alert every
# time Ubuntu published a build. VMs already cloned are full copies and don't change (main.tf ignores
# their clone source).
#
# The file goes from the Mac to pve-srv-1 through the Proxmox API (content type "import", on the
# storage `local`), so the token needs no host-wide rights (Proxmox's download-from-URL would need
# Sys.Modify on /). The storage must allow that content type: scripts/pve-tofu-token.sh --apply vms
# turns it on.

data "http" "ubuntu_sha256sums" {
  url = "${var.ubuntu_image_base}/SHA256SUMS"
}

locals {
  ubuntu_image_name = "ubuntu-26.04-server-cloudimg-amd64.img"
  ubuntu_image_sha256 = one(regex(
    "(?m)^([0-9a-f]{64}) [ *]${replace(local.ubuntu_image_name, ".", "\\.")}$",
    data.http.ubuntu_sha256sums.response_body
  ))
}

resource "proxmox_virtual_environment_file" "ubuntu_2604" {
  node_name    = var.pve_node
  datastore_id = "local"
  content_type = "import"

  # 600+ MB through the API: give a slow link (the Mac over Tailscale) an hour, not the default 30 min.
  timeout_upload = 3600

  # The image is qcow2 inside; Proxmox's import content type goes by the file extension.
  source_file {
    path      = "${var.ubuntu_image_base}/${local.ubuntu_image_name}"
    checksum  = local.ubuntu_image_sha256
    file_name = "ubuntu-26.04-cloudimg-amd64-${substr(local.ubuntu_image_sha256, 0, 12)}.qcow2"
  }
}

resource "proxmox_virtual_environment_vm" "ubuntu_template" {
  node_name = var.pve_node
  vm_id     = var.template_vmid
  name      = "ubuntu-2604-cloud"
  tags      = ["template", "tofu", "ubuntu"]
  template  = true
  started   = false
  on_boot   = false

  agent {
    enabled = false
  }
  operating_system {
    type = "l26"
  }
  serial_device {}
  vga {
    type = "serial0"
  }
  cpu {
    cores = 2
    type  = "host"
  }
  memory {
    dedicated = 2048
    floating  = 0
  }

  scsi_hardware = "virtio-scsi-single"
  disk {
    datastore_id = var.datastore
    interface    = "scsi0"
    import_from  = proxmox_virtual_environment_file.ubuntu_2604.id
    size         = 20
    discard      = "on"
    iothread     = true
    file_format  = "raw"
  }

  network_device {
    bridge = "vmbr1"
  }

  # An empty cloud-init drive; each clone fills in its own (main.tf).
  initialization {
    datastore_id = var.datastore
  }

  # A new image means a new template: the disk is imported only when the VM is created, so the
  # template is replaced whenever the image is. (The playbook-built 9026 was imported and destroyed
  # by the first apply, 2026-12-07.)
  lifecycle {
    replace_triggered_by = [proxmox_virtual_environment_file.ubuntu_2604]
  }
}
