variable "proxmox_endpoint" {
  description = "Any node of the mini-PC Proxmox cluster (the API is cluster-wide)."
  type        = string
  default     = "https://10.10.10.2:8006/"
}

variable "pve_nodes" {
  description = "nodes.txt's host column (management IP) -> Proxmox node name."
  type        = map(string)
  default = {
    "10.10.10.2" = "pve-srv-2"
    "10.10.10.3" = "pve-srv-3"
    "10.10.10.4" = "pve-srv-4"
  }
}

variable "sizes" {
  description = "VM size per role. Memory in MiB. Sized for 3 hosts with 30 GiB each (see README)."
  type = map(object({
    cores     = number
    memory    = number
    os_disk   = number
    data_disk = number # GiB for Longhorn; 0 = none
  }))
  default = {
    controlplane = { cores = 2, memory = 6144, os_disk = 32, data_disk = 0 }
    worker       = { cores = 4, memory = 20480, os_disk = 32, data_disk = 100 }
  }
}

variable "worker_memory_override" {
  description = "Per-node memory (MiB) where a host has room for more than var.sizes."
  type        = map(number)
  # Three hosts since 2026-11-07: each runs one control plane + one worker, 6 + 20 = 26 of 30 GiB,
  # so no override is needed. (With two hosts, w1 had 14 GiB here.)
  default = {}
}

variable "datastore" {
  type    = string
  default = "local-lvm"
}

variable "iso_datastore" {
  type    = string
  default = "local"
}

variable "bridge" {
  type    = string
  default = "vmbr0"
}

variable "vlan" {
  description = "VLAN 30: Talos (used to be k3s)."
  type        = number
  default     = 30
}

variable "storage_vlan" {
  description = "VLAN 40: Storage. The nodes' second NIC, for TrueNAS NFS only (issue #176)."
  type        = number
  default     = 40
}

variable "gateway" {
  type    = string
  default = "10.10.30.254"
}

variable "dns" {
  type    = list(string)
  default = ["10.10.10.8"]
}

variable "kubernetes_version" {
  description = "Kubernetes version in the machine configs (what the cluster runs)."
  type        = string
  default     = "1.37.0"
}
