---
tags: [area/backups, type/decision]
reviewed: 2026-12-18
---

# 10. PBS owns its disks; backups are not stored on the NAS they back up

- **Status:** accepted
- **Date:** 2026 (as built; restated 2026-11-29)

## Context

Proxmox Backup Server could store its datastore on TrueNAS over NFS, or run as an LXC. Either would make the backups depend on another system, and the NAS itself is one of the things being backed up.

## Decision

PBS runs as its own VM with two 8 TB drives passed through, as a local ZFS mirror it owns. TrueNAS gets its own SSDs the same way. Backup tokens can write but not delete; retention is PBS's own job.

## Consequences

- A broken TrueNAS or NFS doesn't stop VM backups, and a compromised Proxmox host can't wipe them.
- Both still sit on pve-srv-1: there is no off-site copy yet (#496), which is the lab's biggest open gap ([Controls](../5-security/Controls.md)).
