## Accessing the Controller

The UniFi Network Application runs as a Docker container on dock-prod (`10.10.10.10`).
A Ubiquiti cloud account is linked to it — unifi.ui.com provides remote access to this same self-hosted controller.

| Access | URL | When to use |
| --- | --- | --- |
| Local | `https://10.10.10.10:8443` | Normal day-to-day — faster, no cloud dependency |
| Local, by name | `https://unifi.hughboi.cc` | Through Traefik on dock-prod. What the `scripts/unifi-*.sh` scripts log in to |
| Remote | `https://unifi.ui.com` | Out-of-band access, or making risky firewall changes (cloud survives a self-inflicted lockout as long as WAN stays up) |

**SSH into UXG Max:**
```sh
ssh ubnt@10.10.10.254
configure
```

**Factory reset / new device defaults:** `ubnt / ubnt` (192.168.1.1)

---

## Order of Operations

Build network → Secure it → Add services

1. Power on UXG Max, plug laptop into LAN port 1, go to `192.168.1.1`
2. Configure in this order:
   1. WAN — DHCP
   2. WAN DNS — `9.9.9.9`, `1.1.1.1` or `1.1.1.2`
   3. VLANs — see [Networks/](Networks/README.md)
   4. Firewall — see [Firewall/](Firewall/README.md)
   5. MAC reservations (static IPs for core infra) → see [Assignments/MAC Reservations.md](Assignments/MAC%20Reservations.md)

> [!NOTE]
> Node provisioning is **not** a UniFi step anymore — nodes install via
> [a USB stick + answer server](../../2-proxmox/provisioning/Overview.md) directly onto VLAN 10. The old
> VLAN 99 DHCP PXE options (66/67) are no longer configured; see the
> [netboot post-mortem](../../2-proxmox/provisioning/_sunset/Netboot/README.md).

---

## Backups

Settings → System → Backup

**Schedule:** Monday / Wednesday / Friday, keep 12 backups (~1 month of coverage)

**Cloud sync:** Not available for self-hosted controllers — automated backups are local only. They land in `/home/hughboi/data/unifi/backup` on dock-prod (`apps/docker/unifi/compose.yaml`), which restic backs up with the rest of the app data (`apps/docker/restic`).

**Before any significant change** (firewall rules, VLAN restructure, firmware update): take a manual backup first. Settings → System → Backup → Download Backup.
