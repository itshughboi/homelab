---
tags: [area/opentofu, type/readme]
---

# bootstrap

Athena (VM 108) on pve-srv-1. It has its own folder because it runs the database that holds every other folder's state ([`apps/docker/tofu-state`](../../apps/docker/tofu-state/README.md)): its own state can't live there (../README.md, State).

- **State:** the committed file `terraform.tfstate`, encrypted by OpenTofu (`state.tf`, key `state_passphrase` in `../backend.sops.yaml`). `scripts/tofu.sh bootstrap apply` stages it after every apply: commit it with the change. No lock: one VM, changed rarely, by hand.
- **Token:** the one of `../vms` (`tofu@pve!vms`, same host and rights).
- **Athena itself** was built by hand and imported (`athena.tf`); `prevent_destroy` stops a plan from ever replacing it. Rebuilding it is a PBS restore, then `ansible/playbooks/ubuntu/setup-athena`.

```
scripts/tofu.sh bootstrap          # plan
scripts/tofu.sh bootstrap apply    # plan, asks, applies, stages the state
```

History: moved here from `../vms` on 2026-12-08 (the import block in `athena.tf` adopted it; the `removed` block in `../vms/imported.tf` dropped it there). The VM was not touched.
