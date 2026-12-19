---
tags: [area/security, type/decision]
reviewed: 2026-12-18
---

# 9. No fail2ban

- **Status:** accepted
- **Date:** 2026-11-30

## Context

fail2ban bans addresses after failed logins and is a common hardening checklist item. Here SSH accepts keys only, no host is reachable from the internet (no port forwards; remote access is Tailscale), and the web logins are passkeys.

## Decision

fail2ban is not installed. What stands in its place: key-only SSH everywhere (`ssh-baseline`, re-applied weekly), no exposure, the gateway's intrusion prevention, and the monthly SSH and account audits.

## Consequences

- One less daemon to run and keep configured, and no risk of it banning the automation.
- If anything is ever exposed to the internet or a password login returns, this decision must be revisited.
