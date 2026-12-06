output "vms" {
  description = "VM ID, address and MAC of each VM."
  value       = { for k, v in proxmox_virtual_environment_vm.vm : k => { vmid = v.vm_id, ip = var.vms[k].ip, mac = var.vms[k].mac } }
}
