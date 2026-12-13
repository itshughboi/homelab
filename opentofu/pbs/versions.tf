terraform {
  # 1.10 or newer: the pg backend's locking changed in 1.10, so older versions must not share the
  # state database (../README.md, State).
  required_version = ">= 1.10"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.118.0" # same as ../talos
    }
  }
}
