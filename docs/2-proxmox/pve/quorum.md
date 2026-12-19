---
tags: [area/proxmox, type/reference]
reviewed: 2026-12-18
---

# Quorum and QDevice: how the votes work

> [!NOTE] This homelab
> The cluster is the 3 mini PCs **without** a QDevice (quorum 2, survives 1 node failure); pve-srv-1 stays outside it. The decision and its reasoning: [2-proxmox/pve/Corosync.md → Quorum](Corosync.md#quorum-3-nodes-no-qdevice). The QDevice setup, if that ever changes: [provisioning/_sunset/QDevice.md](../provisioning/_sunset/QDevice.md). This page is background only, for [Corosync.md](Corosync.md).

**Quorum** is the rule that a Proxmox cluster only makes changes while a strict majority of votes can see each other: `floor(votes / 2) + 1`. Each node has one vote. A **QDevice** is a small service on a machine outside the cluster (`corosync-qnetd`) that adds one extra vote, to break ties.

## Quorum behavior summary

| Cluster configuration | Total votes | Quorum required | Nodes allowed to fail |
| --- | --- | --- | --- |
| 3 nodes | 3 | 2 | 1 |
| 3 nodes + QDevice | 4* | 3 | 1 (but protects specific split-brain layouts) |
| 4 nodes | 4 | 3 | 1 |
| 4 nodes + QDevice | 5 | 3 | 2 |

\* With an odd number of nodes, Corosync's QDevice algorithm usually gives the QDevice no deciding vote unless a tie needs breaking, so 3 nodes + QDevice doesn't automatically survive 2 failures.

With an even number of nodes, a clean 2-2 split leaves **both** halves below quorum: both freeze. That's the safe outcome (no split-brain), just unavailability until a node returns.

## When a QDevice makes sense

You usually don't need one with an odd number of nodes: the odd count is a built-in tie-breaker. It helps in these cases:

1. **An even number of nodes** (e.g. 4): the QDevice makes the total 5, so any 2 nodes can fail. Adding it while still at 3 nodes makes the move to 4 seamless.
2. **Nodes in different places** (2 at one site, 1 at another): if the link to the second site drops *and* a node at the first site fails, the last node loses quorum although it's healthy. A QDevice at a third, independent place (with adjusted votes) survives that.
3. **A weak "third node"** that only exists to vote: a lightweight QDevice on that hardware is simpler than running a full Proxmox install on it.
