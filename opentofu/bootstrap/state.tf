# Tier 0: this folder's state is NOT in Postgres. Athena runs that database (apps/docker/tofu-state),
# so Athena can't be managed from it: if Athena were gone, so would be the state needed to rebuild it.
#
# The state is the local file terraform.tfstate, committed to git. OpenTofu encrypts it (AES-GCM, key
# state_passphrase from ../backend.sops.yaml, passed in as TF_VAR_state_passphrase by
# scripts/tofu.sh), so the copy in git is ciphertext; enforced: it is never written in the clear.
# No lock: one VM, changed rarely, only by hand.
variable "state_passphrase" {
  description = "OpenTofu's state encryption key: state_passphrase in opentofu/backend.sops.yaml."
  type        = string
  sensitive   = true
}

terraform {
  encryption {
    key_provider "pbkdf2" "main" {
      passphrase = var.state_passphrase
    }
    method "aes_gcm" "main" {
      keys = key_provider.pbkdf2.main
    }
    state {
      method   = method.aes_gcm.main
      enforced = true
    }
    plan {
      method   = method.aes_gcm.main
      enforced = true
    }
  }
}
