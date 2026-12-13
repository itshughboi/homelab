# The Proxmox token comes from PROXMOX_VE_API_TOKEN, which scripts/tofu.sh decrypts in memory:
# tofu@pve!vms (role "Tofu": create, clone, configure and power VMs; scripts/pve-tofu-token.sh
# --apply vms) for apply, tofu@pve!plan (read-only, --apply vms-plan) for plans and drift checks.
# Not a data source: those are stored in the state, and the token with them (Audit-2026-12 S-42).

provider "proxmox" {
  endpoint = var.proxmox_endpoint
  insecure = false # pve-srv-1 has a Let's Encrypt certificate for its name
}
