# Proxmox API token tofu@pve!vms on pve-srv-1 (role "Tofu": create, clone, configure and power VMs;
# no user, permission or host management). Made and SOPS-encrypted by
# scripts/pve-tofu-token.sh --apply vms; decrypted in memory by the sops provider, never written to disk.
data "sops_file" "proxmox" {
  source_file = "${path.module}/proxmox.sops.yaml"
}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = data.sops_file.proxmox.data["api_token"]
  insecure  = false # pve-srv-1 has a Let's Encrypt certificate for its name
}
