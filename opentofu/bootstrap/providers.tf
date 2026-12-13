# The Proxmox token comes from PROXMOX_VE_API_TOKEN, which scripts/tofu.sh decrypts from ../vms's
# token files (same host, same rights; the read-only one for plans). Not a data source: those are
# stored in the state, and the token with them (Audit-2026-12 S-42).

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = false # pve-srv-1 has a Let's Encrypt certificate for its name
}
