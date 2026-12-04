# Proxmox API token for tofu@pve on pve-srv-1 (role "Tofu": create, configure and power VMs; no
# user or permission management). Made and SOPS-encrypted by scripts/pve-tofu-token.sh; decrypted
# in memory by the sops provider, never written to disk.
data "sops_file" "proxmox" {
  source_file = "${path.module}/proxmox.sops.yaml"
}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = data.sops_file.proxmox.data["api_token"]
  insecure  = false # pve-srv-1 has a Let's Encrypt certificate for its name
}
