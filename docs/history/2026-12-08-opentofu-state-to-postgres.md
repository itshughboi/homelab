---
tags: [area/opentofu, type/history]
---

# 2026-12-08: OpenTofu state moved into Postgres

Moved from `opentofu/README.md` (State).

Until 2026-12-08 each folder's state was a local file on whichever machine ran `tofu`, with a SOPS-encrypted copy committed after every apply. It moved into Postgres that day (a one-time `tofu init -migrate-state` per folder, reading the old file once through an `unencrypted` fallback that was removed right after), and Athena moved from `vms/` to `bootstrap/`.
