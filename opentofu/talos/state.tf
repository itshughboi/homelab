# State: Postgres on Athena (apps/docker/tofu-state), schema "talos", locked while a run writes it.
# The connection comes from PG_CONN_STR, set by scripts/tofu.sh (an SSH tunnel to Athena's loopback)
# or by Semaphore; it is never in this file.
#
# OpenTofu encrypts the state and saved plans before they leave this machine (AES-GCM, key
# state_passphrase from ../backend.sops.yaml, passed in as TF_VAR_state_passphrase): the database
# only ever holds ciphertext.
variable "state_passphrase" {
  description = "OpenTofu's state encryption key: state_passphrase in opentofu/backend.sops.yaml."
  type        = string
  sensitive   = true
}

terraform {
  backend "pg" {
    schema_name = "talos"
  }

  encryption {
    key_provider "pbkdf2" "main" {
      passphrase = var.state_passphrase
    }
    method "aes_gcm" "main" {
      keys = key_provider.pbkdf2.main
    }
    # enforced: never written in the clear. (The move from the old local file, 2026-12-08, read it
    # once through an "unencrypted" fallback that is gone now.)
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
