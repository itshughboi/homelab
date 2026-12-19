---
tags: [area/dns, type/incident]
reviewed: 2026-12-18
---

# 2026-10-20: Unbound failed one lookup in three over IPv6 it didn't have

Moved from `apps/docker/adguard/README.md`. The rule that came out of it (`do-ip6: no` while dock-prod has no IPv6) is in that README. Unbound has since stopped recursing and forwards to Quad9 over DoT, but the setting and the reason stand.

dock-prod has **no IPv6 route**, and neither has the container. With `do-ip6: yes`, Unbound also sends to the IPv6 addresses of the root/TLD servers, gets no answer, and runs out of its per-lookup send budget: the log shows `request has exceeded the maximum number of sends with 33` and the client gets **SERVFAIL**. Found 2026-10-20 while debugging CI downloads:

- Production Unbound: 692 SERVFAILs in 24 h, led by the root itself (`. NS`), `cloudflare.com`, root-server addresses; `release-assets.githubusercontent.com` failed 5/5 through AdGuard.
- A/B test (two throwaway Unbound containers, same image and config, cold cache, 45 names): `do-ip6: yes` → 17 SERVFAIL, 0.42 s average recursion; `do-ip6: no` → **0 SERVFAIL, 0.20 s**.
- Cache hits (~95%) hid most of it: every cache miss had about a 1-in-3 chance to fail, which looks like random "site can't be reached" on the networks that use AdGuard.

Same trap as BIND9 on Athena (it runs with `-4`). If dock-prod ever gets IPv6, test before turning `do-ip6` back on. `verbosity: 3` had also written a 3.3 GB container log in 5 days (the container now logs to Loki with a size-capped local copy).
