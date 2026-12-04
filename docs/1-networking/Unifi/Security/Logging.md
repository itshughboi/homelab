## NetFlow

Settings → CyberSecure → Traffic Logging → NetFlow / IPFIX

NetFlow records connection metadata — source IP, destination IP, protocol, bytes transferred, duration — for every flow through the gateway. It does **not** capture packet content.

**What it gives you:**
- Traffic visibility per VLAN (who's talking to what, how much bandwidth)
- Security: detect beaconing (IoT device phoning home every 5 minutes), lateral movement, unusual port usage
- Post-incident forensics: reconstruct what happened even after logs roll over

**Collector options (you need one, otherwise there's nothing to send to):**

| Collector | Best for |
| --- | --- |
| ntopng CE (free) | Traffic visualization, per-host/VLAN dashboards |
| nfdump / nfcapd | Raw capture + CLI queries |
| Graylog + NetFlow plugin | If you run Graylog already |

**Recommendation:** enable it only once a collector is running. Without a collector it's useless.

> [!NOTE] State on 2026-11-27: NetFlow is **off**. No collector runs anywhere in the repo, and Alloy cannot receive NetFlow. Turn it on only after a collector exists.

- Protocol: IPFIX (preferred) or NetFlow v9
- Collector port: typically UDP 2055 (ntopng default) or 9995

> [!IMPORTANT] Set Sampling Mode to **Off**
> The gateway offers packet sampling (Hash / Random / Deterministic at a rate like 1:512).
> Sampling exists for high-volume datacenter uplinks where full export would drown the
> collector — it is **wrong for security use**. Beaconing and lateral movement are
> *low-and-slow* signals (a C2 beacon can be one small packet every few minutes); at 1:512
> you will statistically **miss exactly the traffic NetFlow was enabled to catch**. At
> residential homelab flow rates the UXG Max exports every flow easily, so set
> **Sampling Mode → Off** for complete, unsampled capture.
>
> Only the zones you actually want flows from need to be selected. Keep the list trimmed —
> e.g. the sunsetted Provisioning (VLAN 99) zone has no devices and shouldn't be included.

### Hardware Acceleration Cost — why it's safe here

UniFi warns that **NetFlow disables hardware acceleration (offload) and decreases throughput.**
For this network that cost is almost entirely theoretical. The reasoning:

The offload penalty only affects traffic the gateway **routes** — that's WAN and **inter-VLAN**
traffic. It does **not** touch switched **intra-VLAN** traffic, which never reaches the routing/
offload engine at all. The bandwidth-heavy flows here are all deliberately intra-VLAN:

| Flow | VLAN | Switched or routed? | Hit by offload loss? |
| --- | --- | --- | --- |
| PBS ↔ TrueNAS, Longhorn replica sync | Storage (40) | Switched (MTU 9000) | No |
| Corosync heartbeat | Management | Switched | No |
| Talos pod / node east-west | Talos (30) | Switched | No |
| WAN (internet) | — | Routed | Capped by Comcast (~≤1.2 Gbps) anyway |
| Inter-VLAN (SSH, web UIs) | various | Routed | Low bandwidth — control traffic only |

So the only routed paths are WAN (residential-capped, and the UXG Max software-routes well past that) and low-bandwidth management traffic. The scenario the warning is written for — sustained multi-gig **between VLANs through the gateway** — is exactly what this architecture avoids by keeping storage/cluster/Kubernetes traffic switched.

**Verdict:** safe to enable once a collector exists. The security value (beaconing detection, lateral-movement visibility,
forensics) is real, and the throughput cost doesn't land on any path that matters here. It's instantly reversible — to confirm, run `iperf3` across an inter-VLAN path
before/after; you won't see a meaningful difference at residential-WAN scale.

> [!NOTE]
> If you ever only want bandwidth-over-time graphs (not security flow analysis),
> [`unpoller`](#wan-speed-test--grafana) polls the controller API for throughput metrics and
> does **not** disable offload — but it gives none of the per-flow/beaconing detail, so it's not
> a substitute for the security use case.

### WAN Speed Test → Grafana

UniFi's built-in speed test doesn't export results to external systems directly. Two options:

**Option A — unpoller (UniFi Poller) ✅ (in use):** Polls the UniFi controller API and exports general network metrics (throughput, client counts, switch stats). Here it runs in the `unifi` stack on dock-prod ([compose](../../../../apps/docker/unifi/compose.yaml)) with InfluxDB output **off** (`UP_INFLUXDB_DISABLE=true`); Prometheus scrapes it on `unifi-poller:9130` (job `unifipoller` in [prometheus.yaml](../../../../apps/docker/promgraftail/prometheus/prometheus.yaml)). The Grafana dashboards are in `apps/docker/promgraftail/grafana/dashboards/Unifi Poller/`. It does not export scheduled speed test results.

**Option B (not running) — standalone speedtest container:** a `speedtest-cli` or LibreSpeed container on a schedule, exposing results to Prometheus. Independent of UniFi. (The earlier `speedtest-tracker` app is retired: `apps/docker/_sunset/speedtest-tracker/`. InfluxDB is slated for retirement, Roadmap 1.6, so don't build new things on it.)

---

## Activity Logging — Syslog

Settings → CyberSecure → Traffic Logging → Activity Logging

Syslog is the gateway sending its event log (firewall hits, logins, config changes) to another
machine as it happens.

> [!NOTE] State on 2026-11-27: remote syslog is **on**, sent to Alloy on dock-prod: `10.10.10.10` UDP `1542`. Alloy listens inside its container on 1515 (`loki.source.syslog "unifi"` in `apps/docker/promgraftail/alloy/config.alloy`; the compose file publishes `1542:1515/udp`) and writes to Loki with the labels `job="unifi"`, `host="gateway"`. Query in Grafana: `{job="unifi"}`. Confirmed working on 2026-11-27: gateway lines arrive in Loki with correct times. The gateway is chatty (`earlyoom` memory lines and `mcad` inform-interval lines every few seconds); Alloy drops both (`stage.drop` rules in the same file).

The old plan (send syslog to Wazuh, block with CrowdSec) is retired:
[5-security/_sunset/UniFi-Syslog-SIEM.md](../../../5-security/_sunset/UniFi-Syslog-SIEM.md).

### Logging level

UniFi sets verbosity per **category**, each `Normal` / `Verbose` / `Debug`:

| Category | Level | Why |
| --- | --- | --- |
| Device | Normal | AP / switch / gateway state, adoption, provisioning — operational chatter; verbose adds noise with little security value |
| Management | **Verbose** | Admin logins and config changes (who changed which firewall rule). The security-critical audit trail — keep full detail |
| Remote Access | **Verbose** | Cloud / `ui.com` logins are a prime attack surface — full visibility on every remote session |
| System | Normal | System events at baseline; bump only when troubleshooting |

The logic: **Verbose** on the two human/admin-action surfaces (Management, Remote Access)
where forensic detail matters most; **Normal** on the high-volume operational categories
(Device, System) where verbose buys noise, not security.

**Never set Debug as a baseline** anywhere — it floods whatever receives the logs and can tax the gateway. Use
Debug only temporarily on the one category you're actively troubleshooting, then revert.

> [!IMPORTANT]
> These category levels are separate from **per-rule firewall logging**. Ensure DENY rules in
> the firewall have logging enabled — blocked traffic appears in syslog regardless of these
> settings.


### Netconsole — leave OFF

The **Netconsole** checkbox is *not* a security log source — don't enable it for normal
logging. It ships the gateway's raw kernel `printk` output (oopses, panics, hardware faults)
over UDP, and its whole purpose is capturing the messages normal syslog misses **because the
box is crashing before it can flush**. It's unstructured kernel
noise, not firewall/auth/security events.

Turn it on **only temporarily** if you're chasing an unexplained UXG reboot/crash and want the
kernel trace, pointed at a netconsole receiver (not a syslog listener). Off otherwise.

---

## Data Retention

Settings → System → Maintenance → Data Retention

**Yes, increase it.** Default retention is short and you lose forensic history fast.

| Data type | Recommended retention |
| --- | --- |
| Flow / connection records | 90 days |
| Events and alerts | 180 days |
| IPS / threat events | 180 days |

> [!NOTE]
> The gateway's syslog is also kept in Loki (see above). Flow records and IPS events are not: for those, local UniFi retention is the only copy.
> Size the controller's disk accordingly — flow data at 90 days can grow significantly
> on a busy network. The controller runs in the `unifi` Docker stack on dock-prod (10.10.10.10): watch its disk after enabling.
