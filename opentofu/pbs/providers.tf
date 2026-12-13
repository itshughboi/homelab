# The Proxmox token comes from PROXMOX_VE_API_TOKEN, which scripts/tofu.sh decrypts in memory from
# proxmox.sops.yaml (tofu@pve!pbs, role "Tofu"; scripts/pve-tofu-token.sh). Not a data source:
# those are stored in the state, and the token with them (Audit-2026-12 S-42).

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = false # pve-srv-1 has a Let's Encrypt certificate for its name
}
