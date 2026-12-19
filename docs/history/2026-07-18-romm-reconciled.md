---
tags: [area/talos, type/history]
---

# 2026-07-18: RomM reconciled with what was running

Moved from `apps/docker/romm/README.md`. The rule that came out of it (named volumes need an explicit `name:`) is in that README.

Real drift found 2026-07-17 (mysql was an unnamed-in-repo bind mount vs a real named volume in production, assets/library/config.yml paths didn't match) was fixed — see git history around commits `454c5e1`/`c40fa9a` for the full story, including a real Compose gotcha: declaring a volume name that happens to match what you manually pre-created isn't enough — Compose still prefixes it with the project name unless you add an explicit `name:` override, which is why `volumes:` below has one for all three. Also fixed a mount bug where `config.yml` was bound to a path that was actually a directory (`config.yml/config.yml`), an old Docker auto-created-directory mistake.

The ROM library was relocated from local disk to a TrueNAS NFS export (`/mnt/truenas/romm`, backed by `The Archive/Gaming/Romm`) for reuse elsewhere — verified byte-for-byte (md5sum, all 44 files) before deleting the local copy. Upgraded 4.8.1 → 5.0.0 in the same pass, with a `mariadb-dump` backup taken first (`/home/hughboi/romm-backup-pre-5.0.0-*.sql` on dock-prod). SOPS-migrated.

Upgraded 5.0.0 → 5.5.2 on 2026-12-08, with a `romm-db` dump first (`/home/hughboi/romm-backup-pre-5.5.2.sql` on dock-prod). 5.3 replaced `filesystem.roms_folder` with `filesystem.structure` in `config.yaml`; 5.5 removed the classic UI and moved saves to channels and snapshots (migrated on the first start).
