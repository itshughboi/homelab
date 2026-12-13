variable "proxmox_endpoint" {
  description = "pve-srv-1, by name (its certificate is for the name)."
  type        = string
  default     = "https://pve-srv-1.hughboi.cc:8006/"
}

variable "pve_node" {
  type    = string
  default = "pve-srv-1"
}

variable "datastore" {
  type    = string
  default = "local-lvm"
}
