# Proxmox API token for terraform@pve (role "Terraform", mini-PC cluster only), SOPS-encrypted for
# the homelab and Mac age keys. Decrypted in memory by the sops provider; never written to disk.
data "sops_file" "proxmox" {
  source_file = "${path.module}/proxmox.sops.yaml"
}

provider "proxmox" {
  endpoint  = var.proxmox_endpoint
  api_token = data.sops_file.proxmox.data["api_token"]
  insecure  = true # the nodes' self-signed certificates (reached by IP)
}

provider "talos" {}
