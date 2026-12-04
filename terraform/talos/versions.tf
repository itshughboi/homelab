terraform {
  required_version = "~> 1.9"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.118.0"
    }
    talos = {
      source  = "siderolabs/talos"
      version = "0.12.0"
    }
    sops = {
      source  = "carlpett/sops"
      version = "1.4.1"
    }
    local = {
      source  = "hashicorp/local"
      version = "2.9.1"
    }
  }
}
