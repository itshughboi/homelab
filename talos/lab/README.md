---
tags: [area/talos, type/readme]
reviewed: 2026-12-19
---

# The cluster's machine configuration

What the six Talos nodes are, before anything runs on them. OpenTofu reads this folder ([opentofu/talos](../../opentofu/talos/README.md)) and applies it one node at a time.

| | |
|---|---|
| `nodes.txt`, `nodes/` | The node list, and each node's addresses |
| `patches/` | Settings for every node (`common.yaml`), the control planes and the workers |
| `cilium/` | Cilium's chart values: the network must exist before Argo CD does. Argo CD's `cilium` app reads them and is synced by hand |
| `secrets.sops.yaml` | The cluster's own keys. Losing them means a new cluster |
| `env.sh` | `source talos/lab/env.sh` sets up `talosctl` and `kubectl` |
| `scripts/` | The steps `opentofu/talos` doesn't do |
| `TEST-RESULTS.md` | The build log, and what was broken on purpose to see it heal |

`rendered/` and `backups/` are made on the Mac and not in git. Changing a running cluster: [chapter 4](../../docs/9-talos/04-Changing-The-Cluster.md).
