output "nodes" {
  value = { for k, n in local.nodes : k => "${n.role} ${n.ip} on ${n.pve_node} (VM ${n.vmid})" }
}

output "talosconfig" {
  description = "Admin talosconfig: scripts/tofu.sh talos output talosconfig <file>"
  value       = data.talos_client_configuration.this.talos_config
  sensitive   = true
}
