# FileBrowser Quantum

**URL:** https://files.hughboi.cc (LAN + Tailscale; the wildcard DNS record covers the name)

Web file browser for a few TrueNAS folders, so you can look at the NAS in a browser instead of opening an SMB session in Finder or Explorer. Sign-in is Pocket ID. It replaces the old File Browser, whose upstream project went into maintenance-only mode in 2025; that one is retired (`apps/docker/_sunset/file-browser/`).

## What it shows

| Source in the UI | Path on dock-prod | TrueNAS dataset | Access |
|---|---|---|---|
| Homelab | `/mnt/truenas/homelab` | `/mnt/The Archive/Homelab` | read-only |
| ISOs | `/mnt/truenas/isos` | `/mnt/The Archive/ISOs` | read-only |

Read-only is enforced twice: the container mounts each folder with `:ro`, and new users get no modify/create/delete/share permission (`config.yaml`, `userDefaults`). The `talos` dataset (etcd snapshots, Longhorn backups: every cluster secret) is deliberately **not** here, and neither is `Restic` (an encrypted backup repository: nothing readable to browse).

## One-time setup

### 1. Mounts on dock-prod

Both are read-only NFS mounts. Since 2026-11-14 `/etc/fstab` on dock-prod is generated from `ansible/playbooks/docker/nfs-mounts/mounts.yaml` (both mounts are listed there), so the commands below show what was done by hand at first, not how to change a mount today (the `\040` is how fstab writes the space in "The Archive"):

```bash
sudo mkdir -p /mnt/truenas/homelab /mnt/truenas/isos /home/hughboi/data/filebrowser-quantum
sudo chown 1000:1000 /home/hughboi/data/filebrowser-quantum
sudo tee -a /etc/fstab <<'FSTAB'
10.10.10.5:/mnt/The\040Archive/Homelab /mnt/truenas/homelab nfs ro,vers=4.2,_netdev,nofail 0 0
10.10.10.5:/mnt/The\040Archive/ISOs    /mnt/truenas/isos    nfs ro,vers=4.2,_netdev,nofail 0 0
FSTAB
sudo systemctl daemon-reload && sudo mount -a
findmnt -t nfs4 | grep -E "homelab|isos"     # two lines, each with "ro"
```

### 2. Pocket ID client + secrets (one command)

On the Mac, from the repo root. It creates the Pocket ID client "FileBrowser Quantum" (callback `https://files.hughboi.cc/api/auth/oidc/callback`, limited to the group `admin`) through Pocket ID's API and writes its ID and secret, plus the password you type, encrypted into `.env.sops`:

```bash
scripts/pocket-id-client.sh filebrowser-quantum "FileBrowser Quantum" \
  https://files.hughboi.cc/api/auth/oidc/callback \
  FILEBROWSER_OIDC_CLIENT_ID FILEBROWSER_OIDC_CLIENT_SECRET FILEBROWSER_ADMIN_PASSWORD
```

It asks for `FILEBROWSER_ADMIN_PASSWORD` (hidden): the local break-glass `admin` login, 12+ characters, save it in Vaultwarden. It needs a Pocket ID API key (keychain item `pocket-id-api`, or it asks). To let people outside the `admin` group in later: Pocket ID → OIDC Clients → FileBrowser Quantum → allowed groups.

## Deploy and check

Merging deploys it through Semaphore (`apps/docker/deploy-targets.txt`, mode `sops`).

- https://files.hughboi.cc shows a login page with a Pocket ID button; signing in lands on the two sources.
- A member of the Pocket ID group `admin` is an admin here (Settings shows user management).
- Uploading or deleting is refused.
- `docker logs filebrowser-quantum | grep -E "Sources|Auth Methods"` lists the two sources and `[password oidc]`.

## Things to know

- **It won't start while Pocket ID is unreachable.** At startup it fetches Pocket ID's OIDC metadata and exits if that fails. Both run on dock-prod, so after a host reboot it may restart once or twice until Pocket ID is up (`restart: unless-stopped` covers that).
- **A folder that isn't mounted shows up empty**, it doesn't break the app (Docker binds the empty mount point).
- **Adding a folder:** mount it on dock-prod, add the volume line in `compose.yaml` and a source in `config.yaml`.
- **Users and settings live in** `/home/hughboi/data/filebrowser-quantum/database.db` (covered by the restic backup of `/home/hughboi`).
- Config changes are checked by the app at startup: an unknown key or a bad value stops the container, and the deploy's health gate reports it.
