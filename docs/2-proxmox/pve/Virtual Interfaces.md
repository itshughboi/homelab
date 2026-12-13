# Proxmox Virtual Interfaces

Each Proxmox node has one **bridge** (a virtual switch that VMs plug into) on its physical NIC, plus
**VLAN sub-interfaces** (`vmbrX.20`, `vmbrX.40`) for the VLANs the host itself uses. The layout is
written by `ansible/playbooks/proxmox/network-setup/` from `templates/interfaces.j2`; per-node values
are in `ansible/inventories/host_vars/pve-srv-N.yaml`. That playbook is the source of truth: if this
page and the template disagree, the template wins.

---

## Virtual Interface Table

| Interface | VLAN | Gateway | MTU | Notes |
| --- | --- | --- | --- | --- |
| bridge itself (`vmbr1` / `vmbr0`) | 10 (untagged) | 10.10.10.254 | 9000 on pve-srv-1, 1500 on the mini PCs | Management IP sits on the bridge |
| `<bridge>.20` | 20 | None | 1500 | **Not created today.** Future dedicated Corosync link for the mini PCs (`pve_corosync_vlan`); no gateway |
| `<bridge>.40` | 40 | None | 9000 | Storage, jumbo frames, no gateway. **pve-srv-1 only** today |

> [!DANGER] Jumbo Frames on VLAN 40
> Every device on VLAN 40 (Proxmox, TrueNAS, PBS) must be configured for MTU 9000
> end-to-end: switch ports, NICs, bridges, and VMs. Partial MTU support causes
> silent packet loss. Jumbo packets cannot traverse the internet.

---

## Notes Per Interface

**Corosync (cluster heartbeat), mini PCs only:** runs on the management IP over the one cabled port
for now; a dedicated VLAN 20 link comes later ([Corosync.md](Corosync.md)). pve-srv-1 is standalone,
so it has no Corosync interface (its `vmbr1.20` was removed on 2026-10-24).
- Corosync is extremely sensitive to latency
- If a NIC gets saturated with backup/storage traffic, jitter can cause a Fencing event (hard reboot)
- No gateway — completely internal
- IGMP Snooping enabled on the switch port — keeps Corosync multicast surgical, not flooded

**vmbr1.40 (Storage):**
- PBS and Longhorn can saturate the management NIC if on the same interface
- This VLAN provides physical separation of storage traffic
- **No gateway — intentional.** All storage traffic is intra-VLAN: Proxmox nodes talk directly to TrueNAS and PBS on the same /24, no routing needed. OS updates and any other outbound traffic leave via vmbr1.10 (Management). Adding a gateway here would create a routing table entry that could cause Proxmox to try routing traffic through the storage interface — don't add one.
- Jumbo Frames required end-to-end

---

## pve-srv-1 Bridge Config

`vmbr1` is the VLAN-aware trunk on `enp42s0` (2.5 GbE on-board). The node's management IP sits directly on the bridge.

| Name     | Type                 | Ports/Slaves | CIDR          | Gateway      | MTU  | Comment                                            |
| -------- | -------------------- | ------------ | ------------- | ------------ | ---- | -------------------------------------------------- |
| vmbr0    | Linux Bridge         | —            | —             | —            | 1500 | Not used — default empty bridge                    |
| vmbr1    | Linux Bridge (trunk) | enp42s0      | 10.10.10.1/24 | 10.10.10.254 | 9000 | VLAN-aware — management IP lives on bridge directly |
| vmbr1.40 | VLAN                 | vmbr1        | —             | —            | 9000 | Storage — Jumbo Frames — create if not present     |

> [!NOTE] TrueNAS, PBS, and dock-prod are dual-homed on VLAN 40 (storage)
> Each keeps its VLAN 10 management NIC (web UI, SSH) **and** has a second NIC on VLAN 40 for
> storage traffic — TrueNAS `10.10.40.5`, PBS `10.10.40.6`, dock-prod `10.10.40.10`. The steps
> below are how each was configured (reference for a rebuild):
> 1. In Proxmox: VM → Hardware → Add → Network Device → Bridge: `vmbr1`, VLAN Tag: `40`, MTU: `9000`
> 2. Inside TrueNAS: configure the new NIC with static IP `10.10.40.5`, no gateway, DNS `9.9.9.9`
> 3. Inside PBS: configure the new NIC with static IP `10.10.40.6`, no gateway, DNS `9.9.9.9`
> 4. Inside dock-prod: static IP `10.10.40.10`, no gateway (keep the VLAN 10 default route). NIC is defined in [`imported.tf`](../../../opentofu/vms/imported.tf) (on VLAN 10 there today: see [TrueNAS](../../4-storage/TrueNAS/README.md)).
> 5. Add MAC reservations in UniFi for the new NICs (see [MAC Reservations.md](../../1-networking/Unifi/Assignments/MAC%20Reservations.md))
> 6. Update the `TORRENT → TrueNAS NFS` firewall rule destination from `10.10.10.5` → `10.10.40.5` (see Firewall/Rules.md)
> 7. Verify jumbo frames end-to-end: `ping -M do -s 8972 10.10.40.5`
>
> ⚠️ **dock-prod is live production** — prefer hot-adding the NIC in the Proxmox UI over `tofu apply` (which may force a restart).

> [!IMPORTANT]
> `vmbr1` itself must be set to MTU 9000. The parent bridge MTU must be >= the highest sub-interface MTU.
> If vmbr1 stays at 1500, vmbr1.40 will silently drop oversized packets even if the sub-interface shows 9000.

> [!WARNING] **Every new VM must have MTU explicitly set in its network_device config.**
> VM NICs inherit the bridge MTU if left unset. Since vmbr1 is MTU 9000, any VM without an explicit MTU
> will advertise 9000 to its guest OS — even if it's only on VLAN 10 (Management), which is 1500.
>
> | VM type | NIC | MTU to set |
> | --- | --- | --- |
> | Management VMs (athena, dock-prod) | VLAN 10 | `1500` |
> | TrueNAS / PBS — management NIC | VLAN 10 | `1500` |
> | TrueNAS / PBS — storage NIC | VLAN 40 | `9000` |
>
> In OpenTofu: set `mtu = 1500` or `mtu = 9000` in the `network_device` block.
> In Proxmox UI: Hardware → Network Device → Edit → MTU field.

**Available but unused NICs on pve-srv-1:**
- `enp43s0f0-3` — 4-port PCIe card (Right Most / Right / Left / Left Most). Best candidate for dedicated cluster or storage NICs when needed.
- `enp35s0f0/f1` — 2-port card, unused
- `enp36s0` — 1 GbE on-board, unused
- `enp4s0f0-3` — 4-port card, unused

---

## pve-srv-2 / pve-srv-3 / pve-srv-4 Bridge Config

Mini PCs: same bridge layout, only the management IP and NIC name differ. `vmbr0` is the trunk on
the cabled 2.5 GbE port (**left port**, closest to the power cable). The 1 GbE port (`eno1`) and
Wi-Fi are unused. This is what `network-setup` writes (`pve_has_storage_vlan: false`, so no VLAN 40
and MTU 1500):

| Name     | Type                 | Ports/Slaves     | CIDR              | Gateway      | MTU  | Comment |
| -------- | -------------------- | ---------------- | ----------------- | ------------ | ---- | ------- |
| vmbr0    | Linux Bridge (trunk) | 2.5 GbE NIC      | 10.10.10.**x**/24 | 10.10.10.254 | 1500 | VLAN-aware; management IP on the bridge |

> [!NOTE] VLAN 40 on the mini PCs is planned, not configured
> Roadmap Phase 2: storage VLAN 40 (MTU 9000) on the **second NIC** of each mini PC, for Longhorn
> replica traffic between the Talos nodes. Not in `network-setup` yet.

> [!NOTE] pve-srv-4's cabled port is `enp3s0`
> Unlike pve-srv-2 and pve-srv-3 (`enp4s0`). `ansible/inventories/host_vars/pve-srv-4.yaml` has `pve_mgmt_nic: enp3s0`, matching [MAC Reservations](../../1-networking/Unifi/Assignments/MAC%20Reservations.md).

| Node | Management IP |
| --- | --- |
| pve-srv-2 | 10.10.10.2/24 |
| pve-srv-3 | 10.10.10.3/24 |
| pve-srv-4 | 10.10.10.4/24 |

> [!NOTE]
> pve-srv-1 uses `vmbr1` as the trunk; pve-srv-2/3/4 use `vmbr0`. Different bridge names, same function — both are VLAN-aware with the same sub-interface structure.

---

## Planned: rename pve-srv-1's `vmbr1` to `vmbr0`

pve-srv-1's real bridge is `vmbr1` (VLAN-aware, management IP, every VM), and its `vmbr0` is an
empty bridge with no ports; the mini PCs use `vmbr0`. Renaming would make all hosts match. It's
**not done yet** because it means downtime for every VM on pve-srv-1 and moving pve-srv-1's own
management IP. Do it only in a maintenance window, **at pve-srv-1's console** (keyboard and
monitor), in case SSH drops.

1. Check nothing uses the empty `vmbr0`: `grep -l 'bridge=vmbr0' /etc/pve/qemu-server/*.conf`.
2. Back up: `cp /etc/network/interfaces /root/interfaces.before-rename`, and every VM config
   (`/etc/pve/qemu-server/*.conf`).
3. Shut down all guests (`qm list`: 14 NICs on 11 guests as of 2026-10-24).
4. In `/etc/network/interfaces`: delete the empty `vmbr0` stanza, rename `vmbr1` → `vmbr0` and
   `vmbr1.40` → `vmbr0.40` (and its `vlan-raw-device`). `ifreload -a`, then check
   `ip -br addr` shows `vmbr0` with `10.10.10.1` and the gateway pings.
5. `sed -i 's/bridge=vmbr1/bridge=vmbr0/' /etc/pve/qemu-server/*.conf`, start the guests in their
   usual order (TrueNAS, PBS, Athena, dock-prod, Tailscale), check each answers.
6. In the repo: `pve_mgmt_bridge: vmbr0` in `ansible/inventories/host_vars/pve-srv-1.yaml`,
   `bridge = "vmbr0"` in `opentofu/vms/*.tf` and `opentofu/pbs/main.tf`, and the docs that mention `vmbr1` (`grep -rl vmbr1`).

To undo: copy the backed-up `interfaces` and VM configs back, `ifreload -a`, start the guests.

