variable "proxmox_endpoint" {
  description = "pve-srv-1, by name (its certificate is for the name)."
  type        = string
  default     = "https://pve-srv-1.hughboi.cc:8006/"
}

variable "pve_node" {
  type    = string
  default = "pve-srv-1"
}

variable "template_vmid" {
  description = "The Ubuntu 26.04 cloud-init template (ansible/playbooks/proxmox/vm-template-refresh)."
  type        = number
  default     = 9026
}

variable "datastore" {
  type    = string
  default = "local-lvm"
}

# Logins cloud-init puts on every VM for the user hughboi: the Mac, and Semaphore on Athena (so the
# playbooks can reach the VM from its first boot). Public keys, not secrets.
variable "ssh_keys" {
  type = list(string)
  default = [
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIOiFbiQZyO8eVxHFGGxSi6WldRYXHZCmP7wdGQ8N/Fd3 homelab-mac",
    "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIERM6kSim3ldDx26t/s3nJg3j4ALFPVFJuGjRymu7U1g homelab-athena",
  ]
}

# One entry per VM. Address rule (docs/1-networking/Network-Map.md, IP plan): the last number of the
# Management address is the VM's number everywhere: VM ID = 100 + it, and the MAC ends in it
# (BC:24:11:10:10:<n> for 10.10.10.<n>), so the UniFi reservation, the DNS record and this file match.
# data_disk: mounted by ansible/playbooks/ubuntu/vm-base (host_vars data_disk). Kept apart from the
# OS disk so it can be grown while the VM runs, and a full data disk can't fill the OS disk.
variable "vms" {
  type = map(object({
    vmid      = number
    ip        = string # Management address, without prefix
    mac       = string
    cores     = number
    memory    = number # MiB
    disk      = number # GiB (the template's disk is grown to this)
    data_disk = optional(number, 0) # GiB, 0 = none: a second disk (scsi1) for the VM's data (below)
    on_boot   = bool
  }))
  default = {
    # Gitea Actions runner: CI jobs run here, off Athena (no SSH or SOPS key on it).
    "runner" = {
      vmid    = 111
      ip      = "10.10.10.11"
      mac     = "BC:24:11:10:10:11"
      cores   = 4
      memory  = 6144
      disk    = 60
      on_boot = true
    }
    # Central monitoring (Prometheus, Alertmanager, Grafana, Loki), moved off dock-prod. Sized
    # 2026-12-04 from what it used there: ~1.4 GB of memory, ~26 GB of data (Prometheus 25 GB for 30
    # days). The data disk starts at 60 GB because local-lvm on pve-srv-1 was 76 % full; grow it
    # when TrueNAS and PBS have moved to pve-nas (README, "Growing a data disk").
    "monitor" = {
      vmid      = 112
      ip        = "10.10.10.12"
      mac       = "BC:24:11:10:10:12"
      cores     = 4
      memory    = 6144
      disk      = 20
      data_disk = 60
      on_boot   = true
    }
  }
}
