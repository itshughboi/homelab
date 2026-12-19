---
tags: [area/proxmox, type/readme]
reviewed: 2026-12-18
---

# Answer server

How the server behind [the bootstrap runbook](../README.md) works. The steps for using it are in the runbook; this page is reference.

## What it does

The generic installer on the USB stick POSTs the machine's hardware info (JSON, including every NIC's MAC) to `http://10.10.10.1:8000/answer`. `answer_server.py` looks for any of those MACs in `MAC_TO_NODE` and returns that node's file from [`../answers/`](../answers/README.md). No match means HTTP 404, and the installer stops with an error instead of installing.

It's one Python file with no dependencies, read straight from the repo checkout on pve-srv-1. So it depends on nothing but pve-srv-1: no Docker, no other VM, no DNS. Nodes can be installed with every VM down.

| File | What |
|---|---|
| `answer_server.py` | The server. `MAC_TO_NODE` maps MACs to answer files |
| `proxmox-answers.service` | systemd unit for pve-srv-1: `10.10.10.1:8000` only, read-only, no privileges, **no `[Install]` section** (it can't be enabled, so it never starts on boot) |

Settings (environment): `LISTEN_ADDR` (**required**: the management IP; it refuses `0.0.0.0`), `ANSWERS_DIR` (default `/root/homelab/bootstrap/answers`), `LISTEN_PORT` (default `8000`), `AGE_KEY_FILE` (default `/root/.config/age/bootstrap.key`).

**Root password hash:** at startup it decrypts `answers/root-password-hash.age` with `AGE_KEY_FILE` and puts it in place of `@ROOT_PASSWORD_HASH@` in every answer it serves. If the file is missing or won't decrypt, it refuses to start and says why (it never prints the hash). Needs the `age` package (`apt install age`).

## Which MACs it knows

| Node | MACs | Note |
|---|---|---|
| pve-srv-1 | `04:7c:16:87:65:66` | **Commented out**: the host running everything must never auto-wipe |
| pve-srv-2 | `c8:ff:bf:00:80:7c` (`eno1`), `c8:ff:bf:00:80:7d` (`enp4s0`, trunk) | Both seen in the installer's payload, 2026-10-24 |
| pve-srv-3 | `1c:83:41:40:ff:0b` (`eno1`), `1c:83:41:40:ff:0c` (`enp4s0`, trunk) | Seen at its install, 2026-10-24 |
| pve-srv-4 | `c8:ff:bf:03:f3:50` (`eno1`), `c8:ff:bf:03:f3:51` (`enp3s0`, trunk) | Both seen in the installer's payload, 2026-10-24 |
| pbs-test (VM 206) | `bc:24:11:50:42:07` | A PBS VM built by `opentofu/pbs` (the MAC is set in its `variables.tf`); served `pbs-test.toml` |

The installer reports every port's MAC, so any one of a node's MACs is enough.

## Test it without installing anything

```sh
curl http://10.10.10.1:8000/healthz                                   # → ok
curl -X POST http://10.10.10.1:8000/answer \
  -d '{"network_interfaces":[{"mac":"c8:ff:bf:00:80:7c"}]}'          # → pve-srv-2.toml
curl -s -o /dev/null -w '%{http_code}\n' -X POST http://10.10.10.1:8000/answer \
  -d '{"network_interfaces":[{"mac":"04:7c:16:87:65:66"}]}'          # → 404 (pve-srv-1)
```

The journal (`journalctl -fu proxmox-answers`) logs every request's raw payload, the MACs seen and the file served. If a new Proxmox version changes the payload shape (anything other than `network_interfaces[].mac`), every request gets a 404 with `MACs seen: []`: adjust `macs_from_payload()`.

## Which URL is on a stick

The URL is baked into the ISO when it's built. To read it back:

```sh
mount -o loop,ro /root/pve-auto-http.iso /mnt && cat /mnt/auto-installer-mode.toml; umount /mnt
```

The current stick: `http://10.10.10.1:8000/answer` (checked 2026-10-24).

## Security

What it serves holds the root password hash (decrypted in memory, never written to disk) and SSH public keys.

- It listens on the management VLAN only (`10.10.10.1`).
- It runs only during installs: start it, install, stop it.
- For HTTPS, use a self-signed certificate and add `--cert-fingerprint <sha256>` to `prepare-iso` (the installer pins it). Plain HTTP on the management VLAN, for a few minutes, is acceptable here.
- The Proxmox firewall is off at the cluster level today. If you turn it on, allow TCP 8000 from `10.10.10.0/24` to pve-srv-1.

## Optional: automation past the install

A `[first-boot]` section in an answer file (PVE 8.3+) runs a script on first boot, e.g. to trigger the node's own Ansible enrollment.
