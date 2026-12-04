terraform {
  # Run with OpenTofu (tofu), 1.9 or newer. This workspace was never run with Terraform.
  required_version = ">= 1.9"
  required_providers {
    proxmox = {
      source  = "bpg/proxmox"
      version = "0.118.0" # same as ../talos
    }
    sops = {
      source  = "carlpett/sops"
      version = "1.4.1"
    }
  }
}
