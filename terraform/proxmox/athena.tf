resource "proxmox_virtual_environment_vm" "athena" {
  name        = "athena" # Case sensitive
  description = "Management VM - Gitea, DNS, Ansible"
  tags        = ["infrastructure", "management"]
  node_name   = var.proxmox_master
  vm_id       = 100

  # QEMU guest agent: lets PBS freeze the filesystems for a consistent snapshot (databases!),
  # shows the VM's IPs in Proxmox and allows clean shutdowns. The package is installed by Ansible
  # (core-install / setup-athena). Enabling it on a running VM only takes effect after a full
  # stop + start (not a reboot from inside). Set live on 2026-10-22 with `qm set`.
  agent {
    enabled = true
  }

  # Ensure the VM starts after creation
  started = true

  #  lifecycle {
  #    prevent_destroy = true
  #}

  clone {
    vm_id = 9999 # Pre-existing VM template made with Packer we are cloning from
    full  = true
  }

  cpu {
    cores = 4
    type  = "host"
  }

  # 6 GB since 2026-12-03: the CI runner moved to its own VM (terraform/vms, runner). Set live with
  # `qm set 108 --memory 6144` and a full stop + start (this folder has no shared state, see README).
  memory {
    dedicated = 6144
  }

  disk {                       # VERY IMPORTANT. NEEDS TO MATCH WHAT THE TEMPLATE IS ALREADY USING. Otherwise a secondary disk will be created
    datastore_id = "local-lvm" # Change to your storage name (e.g., 'ssd-storage')
    interface    = "scsi0"     # disk that the template uses
    size         = 50          # Size in GB
  }

  network_device {
    bridge  = "vmbr1" # pve-srv-1 uses vmbr1; mini PCs use vmbr0
    vlan_id = 10
    mtu     = 1500
  }

  initialization {
    datastore_id = "local-lvm" # Where the Cloud-init ISO will be stored temporarily

    dns {
      servers = ["9.9.9.9", "1.1.1.1"]
    }
    ip_config {
      ipv4 {
        # Hardcoding the IP for reliability
        address = "10.10.10.8/24" # Adjust the subnet/IP to match your network
        gateway = "10.10.10.254"  # Your router/gateway IP
      }
    }

    user_account {
      username = "hughboi"
      keys     = [var.ssh_public_key]
    }
  }
}
