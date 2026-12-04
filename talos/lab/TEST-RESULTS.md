# Mini-PC Talos cluster: test build with the scripts (2026-10-25)

A first build of the 6-node cluster on pve-srv-2/3 (VLAN 30) with the lab's scripts, to prove the
hardware, network and config before the real build with **Terraform** (`bpg/proxmox` +
`siderolabs/talos`). This cluster is temporary: it gets torn down and rebuilt by Terraform.

> Done 2026-11-07: the cluster was rebuilt with Terraform on three hosts (pve-srv-2/3/4), see `terraform/talos/README.md`. This page is the record of the test build.

## Result: it works

| Check | Result |
|---|---|
| VMs | cp1, cp3, w1 on pve-srv-2; cp2, w2, w3 on pve-srv-3 (`talos/proxmox/talos-lab.sh`) |
| Install | w1 canary, then the other 5: all on their static IPs ~40 s after `apply.sh` |
| Bootstrap | etcd (3 members), Kubernetes v1.37.1, Cilium 1.20.3: `talosctl health` all OK |
| Nodes | 6/6 Ready (w3's Cilium agent started ~2 min after the others; no restarts) |
| Longhorn disks | 100 GB partition ready on w1-w3 (`/dev/sdb1`) |
| Networking | LoadBalancer IP from the new pool (10.10.30.70) served a test page to the Mac over Tailscale; pods reach the internet and services on other nodes; pod DNS resolves cluster names and `*.hughboi.cc` via BIND |
| Host RAM | pve-srv-2: 12 of 30 GiB used; pve-srv-3: 11 of 30 GiB |

Not tested yet: Argo CD and the apps (the dock-prod/Proxmox/PBS firewall rules in issue #176 are
still missing), Longhorn itself, backups to TrueNAS (needs the VLAN 40 NIC, also #176).

## What had to change (carry these into the Terraform build)

1. **Tailscale must route VLAN 30.** The gateway only advertised 10.10.10.0/24 and 10.10.80.0/24,
   so the Mac sent 10.10.30.x out the local Wi-Fi. Fixed: `tailscale set --advertise-routes=
   10.10.10.0/24,10.10.30.0/24,10.10.80.0/24` on tailscale-gateway + approved in the admin console.
2. **VLAN 30 had no DHCP**, and a fresh Talos VM needs an address before it has a config. For this
   test: DHCP **10.10.30.200-220** on VLAN 30 (DHCP Guarding: 10.10.30.254). For Terraform, prefer
   giving each VM its static address up front (Proxmox cloud-init + the Talos `nocloud` image), so
   DHCP can be turned off again.
3. **Two Proxmox hosts:** each VM's host is a column in `nodes.txt`; the VM script creates only its
   own host's VMs, and `apply.sh` asks that host's guest agent for the maintenance IP.
4. **Workers' Talos API (50000) isn't reachable from the Mac by design** (host firewall: node and
   management subnets only; Tailscale arrives as 10.10.80.10). Reach workers through the control
   planes (`talosctl -e 10.10.30.51 -n <worker>`). Control planes' 6443/50000 are open.
5. Host firewall rules now list both the node subnet (10.10.30.0/24) and management
   (10.10.10.0/24: central Prometheus, Tailscale).

## Commands used

```bash
for h in 10.10.10.2 10.10.10.3; do
  scp talos/proxmox/talos-lab.sh talos/proxmox/schematic.yaml root@$h:/root/
  ssh root@$h bash /root/talos-lab.sh
done
cd talos/lab
scripts/gen.sh                         # new secrets (SOPS) + 6 validated configs
scripts/apply.sh w1                    # canary
scripts/apply.sh cp1 cp2 cp3 w2 w3
scripts/bootstrap.sh                   # etcd, kubeconfig, Cilium, LB pool, health
```

## Tear down

```bash
for h in 10.10.10.2 10.10.10.3; do
  ssh root@$h 'for id in $(qm list | awk "/talos-mini/{print \$1}"); do qm stop $id; qm destroy $id --purge; done'
done
rm -rf talos/lab/rendered        # kubeconfig/talosconfig of the destroyed cluster
```
