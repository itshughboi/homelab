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
  description = "The Ubuntu 26.04 cloud-init template (template.tf)."
  type        = number
  default     = 9026
}

variable "ubuntu_image_base" {
  description = "Where the Ubuntu 26.04 cloud image and its SHA256SUMS are (template.tf). Pinned to one build (release-YYYYMMDD), so the template changes when this line does, not whenever Ubuntu publishes a build. The folders: https://cloud-images.ubuntu.com/releases/26.04/"
  type        = string
  default     = "https://cloud-images.ubuntu.com/releases/26.04/release-20261212"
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
    memory    = number              # MiB
    disk      = number              # GiB (the template's disk is grown to this)
    data_disk = optional(number, 0) # GiB, 0 = none: a second disk (scsi1) for the VM's data (below)
    on_boot   = bool
    # A VM outside Management (torrent): its VLAN on vmbr1, gateway and DNS. Defaults = Management.
    vlan    = optional(number, 0) # 0 = untagged (Management)
    gateway = optional(string, "10.10.10.254")
    dns     = optional(list(string), ["10.10.10.8"])
    # A second card on Storage (VLAN 40, MTU 9000, no gateway) for NFS to TrueNAS, the way dock-prod
    # and PBS reach it: routed traffic into Storage does not work (docs/1-networking/Unifi/Firewall/Rules.md).
    storage_ip  = optional(string, "") # "" = no storage card
    storage_mac = optional(string, "")
  }))
  default = {
    # Gitea Actions runner: CI jobs run here, off Athena (no SSH or SOPS key on it).
    # 4 GiB since 2026-12-07 (was 6): CI jobs are short, and pve-srv-1 was out of RAM.
    "runner" = {
      vmid    = 111
      ip      = "10.10.10.11"
      mac     = "BC:24:11:10:10:11"
      cores   = 4
      memory  = 4096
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
    # The UniFi controller as UniFi OS Server (Ubiquiti's installer, Podman inside; no Docker on
    # this VM). Replaces the unifi stack on dock-prod: the standalone controller ends at 10.6.
    # 40 GiB: the installer wants 15 GiB free under /home and 2 GiB in /tmp before it starts.
    "unifi" = {
      vmid    = 113
      ip      = "10.10.10.13"
      mac     = "BC:24:11:10:10:13"
      cores   = 2
      memory  = 4096
      disk    = 40
      on_boot = true
    }
    # The front door (docs/Roadmap.md, Phase 4): Traefik and nothing else. Routes come from a file
    # in git, not from the Docker socket, so nothing here can start or read another container.
    # 2 GiB to start with: Ubuntu, Docker and one Traefik; cut to what it uses once it has run a week.
    # No data disk: its only state is the certificate file.
    "edge" = {
      vmid    = 114
      ip      = "10.10.10.14"
      mac     = "BC:24:11:10:10:14"
      cores   = 2
      memory  = 2048
      disk    = 20
      on_boot = true
    }
    # Sign-in and secrets (docs/Roadmap.md, Phase 4): Pocket ID, oauth2-proxy and Vaultwarden, the
    # things everything else needs to log in, on a VM that runs nothing else. Their data (two SQLite
    # databases and Vaultwarden's attachments, well under 1 GB today) on the data disk.
    # 3 GiB: the three use about 300 MB together on dock-prod; room for upgrades and the backups.
    "auth" = {
      vmid      = 116
      ip        = "10.10.10.16"
      mac       = "BC:24:11:10:10:16"
      cores     = 2
      memory    = 3072
      disk      = 20
      data_disk = 10
      on_boot   = true
    }
    # Downloads (ansible/playbooks/ubuntu/setup-torrent): download jobs now, qBittorrent through
    # Mullvad later. On the Torrent network (VLAN 90): internet only, Quad9
    # for DNS, nothing internal reachable. VM ID and MAC follow the address like the Talos nodes do
    # (10.10.90.10 -> 910). Downloads go to TrueNAS over its own Storage card.
    "torrent" = {
      vmid        = 910
      ip          = "10.10.90.10"
      mac         = "BC:24:11:10:90:10"
      cores       = 2
      memory      = 4096
      disk        = 30
      on_boot     = true
      vlan        = 90
      gateway     = "10.10.90.254"
      dns         = ["9.9.9.9", "149.112.112.112"]
      storage_ip  = "10.10.40.90"
      storage_mac = "BC:24:11:10:40:90"
    }
  }
}
