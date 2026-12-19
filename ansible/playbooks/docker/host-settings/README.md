---
tags: [area/ansible, type/readme]
---

# dock-prod host settings

Host-level settings on dock-prod that containers depend on and that used to exist only on the host. Found by `playbooks/ubuntu/drift-report` on 2026-11-14.

```bash
cd ~/homelab/ansible
ansible-playbook playbooks/docker/host-settings/main.yaml --check --diff
ansible-playbook playbooks/docker/host-settings/main.yaml
```

| Setting | Where | Needed by |
|---|---|---|
| `options i915 enable_guc=3` | `/etc/modprobe.d/i915.conf` | Intel Arc A380: firmware loading for hardware transcoding (Jellyfin) |
| `options xe force_probe=56a5` | `/etc/modprobe.d/xe.conf` | Binds the xe driver to the A380 |
| `intel-media-va-driver-non-free`, `vainfo` | apt | VA-API on the host; `vainfo` is the test |
| `vm.overcommit_memory = 1` | `/etc/sysctl.d/60-homelab.conf` | Redis in several compose stacks |
| `net.ipv4.ip_forward = 1` | `/etc/sysctl.d/60-homelab.conf` | Docker networks, Tailscale |
| `DNSStubListener=no` | `/etc/systemd/resolved.conf.d/no-stub.conf` | Was for AdGuard's port 53 (retired 2026-12-15). Kept off: nothing on dock-prod uses a local stub, it asks BIND |

The values are the ones that were on the host. The first run only moves the kernel and resolved settings from hand-edited package files into their own files, which is what makes the drift report stop listing `/etc/sysctl.conf` and `/etc/systemd/resolved.conf`.

A change to a modprobe file rebuilds the initramfs and needs a reboot; the playbook says so and does not reboot.

## Not here yet

Tailscale, `sops` and `age` were also installed on dock-prod by hand.
