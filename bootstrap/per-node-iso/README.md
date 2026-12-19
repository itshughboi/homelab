---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Reinstall pve-srv-1 (per-node ISO)

pve-srv-1 normally runs the answer server, so it can't serve its own answers while it's being wiped. Instead, bake its answer file into its own ISO: the install then needs no server at all.

Not for the mini PCs: they use the generic stick ([the bootstrap runbook](../README.md)).

> [!CAUTION] This erases pve-srv-1's NVMe
> Everything on pve-srv-1 runs from it. Back up first (PBS, `/etc/pve`), and move or stop what must keep running. The answer file only touches `nvme0n1`: the HDDs and SSDs with backups and data are left alone.

## Steps

On another Proxmox node (the tool is amd64-only), with the repo checked out:

```sh
cd ~/homelab/bootstrap/per-node-iso
ONLY=pve-srv-1 ./make-isos.sh /root/proxmox-ve_9.2-1.iso
# → out/pve-srv-1-auto.iso
```

Write `out/pve-srv-1-auto.iso` directly to a USB stick with `dd`, as in the runbook's *Build the stick* (not via Ventoy). Boot pve-srv-1 from it: it installs on its NVMe and comes back on `10.10.10.1`, with the management IP on `enp42s0`. Then follow the runbook's *After the install*.

`make-isos.sh` without `ONLY` builds an ISO for every answer file. The ISOs land in `out/`, which git doesn't track: delete them when done, since they contain the password hash and go stale when an answer file changes.

## Alternative

Uncomment pve-srv-1's MAC in `../answer-server/answer_server.py` and run the server on pve-srv-2 (set `LISTEN_ADDR=10.10.10.2` in the unit and build a stick for `http://10.10.10.2:8000/answer`). More moving parts; the per-node ISO is simpler for a one-off.
