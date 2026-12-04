output "nodes" {
  value = { for k, n in local.nodes : k => "${n.role} ${n.ip} on ${n.pve_node} (VM ${n.vmid})" }
}
