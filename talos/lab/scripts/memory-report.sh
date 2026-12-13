#!/usr/bin/env bash
# Memory sizing report for the Talos cluster, from the central Prometheus (monitor VM), so limits are
# set from real use instead of guesses. For each container: typical use (p50) and peak (max) over
# the window, its current request/limit, and a suggestion. Read-only.
#   talos/lab/scripts/memory-report.sh            # last 7 days
#   talos/lab/scripts/memory-report.sh 14d
# Rule of thumb for this homelab (1-2 users): request ≈ p50 rounded up, limit ≈ 2 × peak (min 128Mi),
# and never below what's in use now. Flagged: peak above 80% of the limit (raise it), or limit more
# than 4 × peak on anything over 256Mi (probably wasteful). Run it after a week of normal use.
set -euo pipefail
WINDOW=${1:-7d}
q() { ssh -o BatchMode=yes -o ConnectTimeout=8 -o IdentitiesOnly=yes -i ~/.ssh/homelab-mac_id_ed25519 hughboi@10.10.10.12 \
  "docker exec prometheus wget -qO- 'http://localhost:9090/api/v1/query?query=$(python3 -c 'import sys,urllib.parse; print(urllib.parse.quote(sys.argv[1]))' "$1")'"; }
SEL='cluster="talos",container!="",container!="POD"'
q "max by (namespace,container) (max_over_time(container_memory_working_set_bytes{$SEL}[$WINDOW]))"      > /tmp/mr-peak.$$
q "max by (namespace,container) (quantile_over_time(0.5, container_memory_working_set_bytes{$SEL}[$WINDOW]))" > /tmp/mr-p50.$$
q "max by (namespace,container) (kube_pod_container_resource_limits{cluster=\"talos\",resource=\"memory\"})"   > /tmp/mr-lim.$$
q "max by (namespace,container) (kube_pod_container_resource_requests{cluster=\"talos\",resource=\"memory\"})" > /tmp/mr-req.$$
python3 - "$WINDOW" /tmp/mr-peak.$$ /tmp/mr-p50.$$ /tmp/mr-lim.$$ /tmp/mr-req.$$ <<'PY'
import json, math, sys
win, files = sys.argv[1], sys.argv[2:]
def load(f):
    return {(r["metric"].get("namespace"), r["metric"].get("container")): float(r["value"][1]) / 2**20
            for r in json.load(open(f))["data"]["result"]}
peak, p50, lim, req = (load(f) for f in files)
up = lambda v, s=64: int(math.ceil(v / s) * s)
rows = []
for k, pk in peak.items():
    l, r, m = lim.get(k), req.get(k), p50.get(k, pk)
    s_req, s_lim = up(m), max(128, up(2 * pk, 128))
    flag = ""
    if l and pk > 0.8 * l: flag = "RAISE"
    elif l and pk > 256 and l > 4 * pk: flag = "high?"
    elif not l: flag = "no limit"
    rows.append((flag != "", flag, k, m, pk, r, l, s_req, s_lim))
rows.sort(key=lambda x: (not x[0], -(x[4] / x[6]) if x[6] else 0))
print(f"Memory over the last {win} (MiB). Suggested: request ≈ p50, limit ≈ 2 × peak.")
print(f"{'flag':9}{'namespace/container':42}{'p50':>7}{'peak':>7}{'req':>7}{'limit':>7}  -> {'req':>5} {'limit':>6}")
for _, flag, (ns, c), m, pk, r, l, sr, sl in rows:
    if flag or (l and pk > 0.5 * l):
        print(f"{flag:9}{(ns + '/' + c)[:41]:42}{m:7.0f}{pk:7.0f}{(r or 0):7.0f}{(l or 0):7.0f}  -> {sr:5d} {sl:6d}")
print(f"({len(rows)} containers; only flagged ones and those above 50% of their limit are listed)")
PY
rm -f /tmp/mr-*.$$
