---
tags: [area/ansible, type/readme]
reviewed: 2026-12-18
---

# Network Tests

Ansible playbooks for network performance testing, troubleshooting, and auditing. They all use the shared inventory `ansible/inventories/hosts.ini` (the per-playbook `inventory.yaml` files were removed); each is also a Semaphore template named `net-<playbook>` (`net-bandwidth`, `net-latency-jitter`, ...). None runs on a schedule. A retired one, `dns-latency` (its query files were empty), is in `ansible/playbooks/_sunset/dns-latency/`.

All playbooks follow the same pattern:
1. Run tests on remote hosts
2. Write results to `/tmp/<playbook-name>/` on each host
3. Fetch results back to the controller node

---

## Playbooks

### `bandwidth/`
**Tools:** `iperf3`

iperf3 throughput test between hosts. Picks one host as the server (`[iperf_server]`, dock-prod in `hosts.ini`), runs TCP, UDP, and reverse tests from all clients (`[iperf_clients]`, Athena).

```sh
(cd ansible && ansible-playbook playbooks/network-tests/bandwidth/main.yaml)
```

Key vars in `main.yaml`:
- `duration` — seconds per test (default: 10)
- `parallel` — parallel TCP streams (default: 4)

---

### `latency-jitter/`
**Tools:** `ping`, `hping3`

Measures RTT min/avg/max/mdev and jitter (inter-packet delay variation) to a list of targets. Useful for identifying flapping links or noisy uplinks.

```sh
(cd ansible && ansible-playbook playbooks/network-tests/latency-jitter/main.yaml)
```

---

### `traceroute/`
**Tools:** `mtr`, `traceroute`

Path analysis to each target — maps every hop with per-hop RTT and loss %. MTR gives richer output than traceroute alone. Run from multiple VLANs to verify routing symmetry.

```sh
(cd ansible && ansible-playbook playbooks/network-tests/traceroute/main.yaml)
```

---

### `port-scan/`
**Tools:** `nmap`

TCP connect scan against a configurable list of targets and ports. Run from hosts in different VLANs to validate firewall rules from multiple vantage points.

```sh
(cd ansible && ansible-playbook playbooks/network-tests/port-scan/main.yaml)
```

> Uses `-sT` (TCP connect) not `-sS` (SYN scan) — doesn't require raw sockets, works without root on most setups.

---

### `interface-stats/`
**Tools:** `ethtool`, `ip`

NIC audit: speed, duplex, MTU, and RX/TX error/drop/overrun counters. Flags any interface with errors > 0. Useful after cable swaps, switch changes, or when diagnosing mysterious throughput degradation.

```sh
(cd ansible && ansible-playbook playbooks/network-tests/interface-stats/main.yaml)
```

The playbook will **fail** if errors are detected (so it works as a Semaphore alert). Comment out the last task to run it as a report-only audit.

---

### `mtu-discovery/`
**Tools:** `ping` with DF bit

Probes path MTU between hosts and a list of targets. Tests multiple sizes (9000, 1500, 1492, 1472, 1420, 1280, 576) and reports which pass without fragmentation. Essential for diagnosing:
- VPN tunnel MTU mismatches
- Jumbo frame issues
- Large-file transfer failures that don't appear on small packets

```sh
(cd ansible && ansible-playbook playbooks/network-tests/mtu-discovery/main.yaml)
```

---

### `arp-table/`
**Tools:** `ip neigh`, `arp`

ARP/neighbor table audit. Checks for:
- Duplicate IPs (same IP, multiple MACs — potential ARP spoofing or misconfiguration)
- FAILED/INCOMPLETE neighbor entries
- Gateway MAC consistency across all hosts (all hosts should see the same MAC)

```sh
(cd ansible && ansible-playbook playbooks/network-tests/arp-table/main.yaml)
```

---

### `connectivity-matrix/`
**Tools:** `ping`

Full-mesh connectivity test. Every host pings every other host and builds a pass/fail grid. Run after any firewall change or VLAN reconfiguration to confirm expected reachability.

```sh
(cd ansible && ansible-playbook playbooks/network-tests/connectivity-matrix/main.yaml)
```

Output example:
```
Source: proxmox-01
[ OK ] proxmox-02 (10.10.10.11)
[ OK ] proxmox-03 (10.10.10.12)
[FAIL] k3s-node-01 (10.10.20.10) — 100% packet loss
```

---

## Running in Semaphore

None of these is a Semaphore template today. To add one: an entry in `ansible/semaphore/templates.json` (playbook `ansible/playbooks/network-tests/<name>/main.yaml`, inventory `homelab`), then `scripts/semaphore-templates.sh --apply` after the merge (see `ansible/semaphore/README.md`).

Results are written to `/tmp/` on each target and fetched to the Semaphore runner's `/tmp/`. To persist results, add a `fetch` → local archive step or point the `results_dir` at a shared NFS path.
