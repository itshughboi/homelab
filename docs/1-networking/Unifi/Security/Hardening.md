## Encrypted DNS

Two separate settings, two separate scopes:

**Client traffic — CyberSecure → Encrypted DNS**

Intercepts outbound DNS from clients and proxies it through DoH/DoT to the chosen provider (Cloudflare, Quad9, etc.). This is what makes client queries encrypted. Has no effect on the gateway's own DNS.

> [!NOTE]
> Which resolver each network uses is decided in one place: [DNS-Design](../../DNS-Design.md), and set per network by `scripts/unifi-dhcp.sh` from `network/unifi/dhcp.tsv`. Since 2026-11-27: Management and OOB use BIND9 (`10.10.10.8`); Talos and Tailscale use BIND9 only (AdGuard fallback removed 2026-12-01); IoT, Home, Guest, Torrent and Provisioning use Quad9 directly. CyberSecure Encrypted DNS would bypass the internal resolvers, so only enable it on networks that do not use them.

**Gateway's own resolver — Settings → Internet → DNS**

Controls DNS for the UXG Max itself (system updates, controller calls). Accepts IPv4 only — no DoH support in the UI. Set to Auto (ISP DHCP) or a public IPv4 like `9.9.9.9`. There is no native way to make the gateway's own resolver use DoH without CLI configuration.

The higher-impact config is Bind9 forwarding upstream via Quad9 — see [Networks/DNS.md](../Networks/DNS.md).

The authoritative DNS document is [DNS-Design](../../DNS-Design.md); [Networks/DNS.md](../Networks/DNS.md) describes the UniFi side of it. This page only covers the gateway's own settings.

---

THIS ENTIRE FILE CAN BE MERGED INTO DNS.MD!!!