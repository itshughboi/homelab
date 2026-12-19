---
tags: [area/network, type/readme]
reviewed: 2026-12-18
---

# UniFi security settings

UniFi security features outside the firewall rule tables. Firewall rules → [Firewall/](../Firewall/README.md). DNS config → [Networks/DNS.md](../Networks/DNS.md).

| File                         | Contents                                                     |
| ---------------------------- | ------------------------------------------------------------ |
| [Threat.md](Threat.md)       | IPS, region blocking, honeypot, rogue DHCP, security posture |
| [Logging.md](Logging.md)     | NetFlow, unpoller metrics, syslog, log levels, data retention |

Retired: the UniFi syslog → Wazuh/CrowdSec pipeline ([5-security/_sunset/UniFi-Syslog-SIEM.md](../../../5-security/_sunset/UniFi-Syslog-SIEM.md)).

The gateway's own DNS and CyberSecure Encrypted DNS: [Networks/DNS.md](../Networks/DNS.md). These are controller settings, not in git; the current state shows in `scripts/unifi-audit.sh`'s dump.
