output "vms" {
  description = "VM ID and management MAC of each PBS VM."
  value       = { for k, v in proxmox_virtual_environment_vm.pbs : k => { vmid = v.vm_id, mac = var.vms[k].mac } }
}
