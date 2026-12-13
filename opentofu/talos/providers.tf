# The Proxmox token comes from PROXMOX_VE_API_TOKEN, which scripts/tofu.sh decrypts in memory from
# proxmox.sops.yaml (terraform@pve!tf, role "Terraform", mini-PC cluster only). Not a data source:
# those are stored in the state, and the token with them (Audit-2026-12 S-42).

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = true # the nodes' self-signed certificates (reached by IP)
}

provider "talos" {}
