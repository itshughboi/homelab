---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# synology-mount

dock-prod's mount of the Synology `jellyfin` share (`//10.10.10.87/jellyfin` → `/mnt/jellyfin`), used read-only by Jellyfin for the Concerts collection (5.8 TB, issue #138).

- Credentials: `/etc/samba/synology-jellyfin.cred`, root-only (0600), two lines: `username=<share user>` and `password=<password>`. Never in a unit file, never in git.
- `mnt-jellyfin.automount` mounts the share on first access (also after a reboot, whenever the Synology is reachable), so there's no one-shot boot mount that can fail and stay failed.
- Jellyfin binds `/mnt/jellyfin/Concerts` read-only with `create_host_path: false`: if the share isn't mounted, that path doesn't exist and Docker refuses to start Jellyfin. That beats Jellyfin scanning an empty folder and dropping the library.

## Changing the Synology password

1. Change it on the Synology (Control Panel → User).
2. Rewrite the credentials file without the password ever showing: on dock-prod, `sudo install -m 600 -o root -g root /dev/null /etc/samba/synology-jellyfin.cred && sudo nano /etc/samba/synology-jellyfin.cred` (two lines `username=` / `password=`), or from the Mac with the helper used on 2026-10-21 (reads the password with `read -s` and pipes it over SSH).
3. Remount: `sudo systemctl stop mnt-jellyfin.mount && ls /mnt/jellyfin/Concerts` (the automount mounts it again with the new password), then `docker restart jellyfin`.

## Check

```sh
findmnt /mnt/jellyfin          # cifs, //10.10.10.87/jellyfin
systemctl status mnt-jellyfin.automount mnt-jellyfin.mount
ls /mnt/jellyfin/Concerts | wc -l
```
