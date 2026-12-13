terraform {
  # 1.10 or newer, like every folder here (../README.md, State).
  required_version = ">= 1.10"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.118.0" # same as ../vms
    }
  }
}
