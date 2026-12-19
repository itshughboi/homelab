---
tags: [area/proxmox, type/reference]
reviewed: 2026-12-18
---

# Corosync — the cluster heartbeat

Corosync is how Proxmox nodes in a cluster keep track of each other (membership and **quorum**: the majority that must agree before anything changes). If a node stops hearing the others, the side without quorum stops changing VMs, so heartbeat reliability is cluster stability.

## The cluster: the three mini PCs only

The cluster is called **`homelab`**.

| Node | In the cluster | Corosync link 0 |
|---|---|---|
| pve-srv-1 | **No: standalone, on purpose** | – |
| pve-srv-2 | Yes | 10.10.10.2 (management, `vmbr0` on `enp4s0`) |
| pve-srv-3 | Yes | 10.10.10.3 (management, `vmbr0` on `enp4s0`) |
| pve-srv-4 | Yes (joined 2026-11-07) | 10.10.10.4 (management, `vmbr0` on `enp3s0`) |

**Why pve-srv-1 stays out:** it runs every server VM (Athena, edge, auth, monitor, TrueNAS, PBS, …). Outside a cluster it never depends on quorum, so the mini PCs being off or broken can never freeze it, and no QDevice is needed. How to form the cluster: [provisioning/README.md](../provisioning/README.md#form-the-cluster).

## One link, on the one NIC (for now)

Each mini PC has one cabled port today, so Corosync runs on the **management network** (VLAN 10, the node's normal IP) over that port. That's what `pvecm create`/`pvecm add` use when no `--link0` is given. It shares the port with VM and backup traffic, and Corosync is sensitive to latency, so a large backup or copy saturating the port can delay heartbeats. Corosync traffic is DSCP-tagged ([QoS.md](../../1-networking/Unifi/Networks/QoS.md)), which helps but doesn't isolate it.

**End goal, once there are enough switch ports:** cable each node's second port (`eno1`, the onboard 1 GbE, plenty for Corosync) to a dedicated Corosync network as **link 0**, and keep the management network as **link 1**, the backup path. That gives the heartbeat its own wire. That network needs a new VLAN: 20 was meant for it but is OOB since 2026-11-27, when the unused Cluster network was removed. Adding a link later is a `corosync.conf` edit (below).

## Quorum: 3 nodes, no QDevice

| Nodes up | Votes | Quorum (2 needed) | What happens |
|---|---|---|---|
| 3 of 3 | 3 | ✅ | Normal |
| 2 of 3 | 2 | ✅ | Normal: the cluster tolerates **one** node down |
| 1 of 3 | 1 | ❌ | VMs keep running, but nothing can be started, stopped or changed |

**With only one node up** nothing can be changed (the same was true with one node down while the cluster had two members, before pve-srv-4 joined on 2026-11-07). If you need the surviving node, run `pvecm expected 1` on it. It's temporary (it resets when the other nodes return); don't leave it like that.

A QDevice (a tie-breaker vote on another machine) is intentionally skipped; the setup is kept in [provisioning/_sunset/QDevice.md](../provisioning/_sunset/QDevice.md). How votes work in general: [quorum.md](quorum.md).

## Adding the second link later

Edit `/etc/pve/corosync.conf` on **one** node (it syncs to the others). **Bump `config_version`** on every edit, and check it twice: a broken file can take the cluster offline.

```ini
totem {
    cluster_name: homelab
    config_version: <bump this>
    transport: knet
    interface {
        linknumber: 0          # a dedicated Corosync network (its own VLAN, eno1)
    }
    interface {
        linknumber: 1          # management network (backup path)
    }
}

nodelist {
    node {
        name: pve-srv-2
        nodeid: 1
        ring0_addr: 10.10.20.2
        ring1_addr: 10.10.10.2
    }
    # ... pve-srv-3 (.20.3 / .10.3), pve-srv-4 (.20.4 / .10.4)
}
```

Each node first needs an IP on that network: set `pve_corosync_vlan: true` and `pve_corosync_ip` in its `ansible/inventories/host_vars/` file, then run the network-setup playbook. Afterwards `corosync-cfgtool -s` and `pvecm status` should show both links connected on every node.

## Related

- Time sync matters for Corosync: every host uses public NTP (an internal NTP source was [decided against](../../1-networking/_sunset/NTP.md)).
- The networks, and why VLAN 20 is OOB now: [VLANs + VMs.md](../../1-networking/Unifi/Networks/VLANs%20+%20VMs.md).
