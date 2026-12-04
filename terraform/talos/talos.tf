# Cluster identity: imported once from ../../talos/lab/secrets.sops.yaml (README "Build"), so the
# scripts and Terraform share it. Terraform state therefore holds the secrets: it's git-ignored and
# only committed SOPS-encrypted (terraform.tfstate.sops.json).
resource "talos_machine_secrets" "this" {
  lifecycle {
    prevent_destroy = true
    # The import records talos_version "v1.3"; changing it would REGENERATE every cert and key.
    # It only matters when creating secrets, so it's ignored (node configs set v1.14.x themselves).
    ignore_changes = [talos_version]
  }
}

data "talos_machine_configuration" "node" {
  for_each         = local.nodes
  cluster_name     = local.cluster_name
  cluster_endpoint = "https://${local.vip}:6443"
  machine_type     = each.value.role
  machine_secrets  = talos_machine_secrets.this.machine_secrets
  talos_version    = local.talos_version
  # Pinned: the provider's default would change with provider upgrades. Upgrading Kubernetes is
  # `talosctl upgrade-k8s --to <version>` first, then this value (docs/9-talos/12-Day2-Ops.md).
  kubernetes_version = var.kubernetes_version
  docs               = false
  examples           = false
  config_patches = concat(
    [file("${local.lab}/patches/common.yaml")],
    [file("${local.lab}/patches/${each.value.role}.yaml")],
    [file("${local.lab}/nodes/${each.key}.yaml")],
  )
}

data "talos_client_configuration" "this" {
  cluster_name         = local.cluster_name
  client_configuration = talos_machine_secrets.this.client_configuration
  endpoints            = [for n in local.nodes : n.ip if n.role == "controlplane"]
  nodes                = [for n in local.nodes : n.ip if n.role == "controlplane"]
}

resource "talos_machine_configuration_apply" "node" {
  for_each                    = local.nodes
  client_configuration        = talos_machine_secrets.this.client_configuration
  machine_configuration_input = data.talos_machine_configuration.node[each.key].machine_configuration
  node                        = each.value.ip # maintenance mode on the cloud-init IP, then the same static IP
  endpoint                    = each.value.ip
  depends_on                  = [proxmox_virtual_environment_vm.node]
}

resource "talos_machine_bootstrap" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = [for k, n in local.nodes : n.ip if n.role == "controlplane"][0]
  depends_on           = [talos_machine_configuration_apply.node]
}

resource "talos_cluster_kubeconfig" "this" {
  client_configuration = talos_machine_secrets.this.client_configuration
  node                 = [for k, n in local.nodes : n.ip if n.role == "controlplane"][0]
  endpoint             = local.vip
  depends_on           = [talos_machine_bootstrap.this]
}

# talosconfig in the same place the scripts use, so scripts/bootstrap.sh (Cilium) and deploy.sh
# (Argo CD) work right after `apply`.
resource "local_sensitive_file" "talosconfig" {
  content         = data.talos_client_configuration.this.talos_config
  filename        = "${local.lab}/rendered/talosconfig"
  file_permission = "0600"
}

# The kubeconfig file itself is written by talos/lab/scripts/bootstrap.sh (talosctl kubeconfig, a
# fresh client cert each run); writing it here too made the two fight over the file.
