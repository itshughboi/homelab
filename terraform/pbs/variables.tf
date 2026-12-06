variable "proxmox_endpoint" {
  description = "pve-srv-1, by name (its certificate is for the name)."
  type        = string
  default     = "https://pve-srv-1.hughboi.cc:8006/"
}

variable "pve_node" {
  type    = string
  default = "pve-srv-1"
}

# One entry per PBS VM this workspace builds. The MAC of the management card is what the answer
# server on pve-srv-1 recognises the VM by (bootstrap/answer-server/answer_server.py), and the
# answer file of the same name (bootstrap/answers/<name>.toml) carries its address: keep the three
# in step.
variable "vms" {
  type = map(object({
    vmid     = number
    mac      = string # management card (VLAN 10, untagged on vmbr1)
    cores    = number
    memory   = number # MiB
    os_disk  = number # GiB
    on_boot  = bool
    data_nic = bool   # second card on the Storage VLAN (40), MTU 9000
  }))
  default = {
    "pbs-test" = {
      vmid     = 206 # 10.10.10.206: test VMs live above the DHCP pool (.7 is pve-nas now)
      mac      = "BC:24:11:50:42:07"
      cores    = 2
      memory   = 4096
      os_disk  = 25
      on_boot  = false
      data_nic = true
    }
  }
}

variable "installer_iso" {
  description = "The PBS ISO prepared for unattended install (README, step 2), as a Proxmox volume ID."
  type        = string
  default     = "local:iso/pbs-auto-http.iso"
}

variable "datastore" {
  type    = string
  default = "local-lvm"
}
