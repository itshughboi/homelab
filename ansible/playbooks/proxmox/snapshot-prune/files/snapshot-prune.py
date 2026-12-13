#!/usr/bin/env python3
"""Delete old pre-maintenance snapshots on this Proxmox host. Run by the snapshot-prune playbook.

  snapshot-prune.py --pattern ansible- --max-age-days 7 [--dry-run]

Only touches snapshots whose name starts with the pattern and carries a date (ansible-YYYY-MM-DD,
as snapshot-all-vms names them) at least max-age-days old. Exits 1 when a delete failed.
"""
import argparse
import datetime
import re
import subprocess
import sys


def ids(tool):
    out = subprocess.run([tool, "list"], capture_output=True, text=True).stdout
    return [line.split()[0] for line in out.splitlines()[1:] if line.split()]


def snapshots(tool, vmid):
    res = subprocess.run([tool, "listsnapshot", vmid], capture_output=True, text=True)
    if res.returncode != 0:
        return []
    names = []
    for line in res.stdout.splitlines():
        parts = line.split()
        if len(parts) >= 2 and parts[0].endswith("->"):
            names.append(parts[1])
    return names


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--pattern", default="ansible-")
    ap.add_argument("--max-age-days", type=int, default=7)
    ap.add_argument("--dry-run", action="store_true")
    args = ap.parse_args()

    today = datetime.date.today()
    cutoff = today - datetime.timedelta(days=args.max_age_days)
    found = []
    for tool in ("qm", "pct"):
        for vmid in ids(tool):
            for name in snapshots(tool, vmid):
                if not name.startswith(args.pattern):
                    continue
                m = re.search(r"(\d{4}-\d{2}-\d{2})", name)
                if not m:
                    continue
                try:
                    day = datetime.date.fromisoformat(m.group(1))
                except ValueError:
                    continue
                if day <= cutoff:
                    found.append((tool, vmid, name, (today - day).days))

    if not found:
        print(f"Nothing to prune: no {args.pattern}* snapshot is {args.max_age_days} days old or more")
        return 0
    print(f"Found {len(found)} snapshots to prune:")
    failed = 0
    for tool, vmid, name, age in found:
        line = f"  {tool} vmid={vmid} snap={name} age={age}d"
        if args.dry_run:
            print(line + " [DRY RUN - would delete]")
            continue
        res = subprocess.run([tool, "delsnapshot", vmid, name], capture_output=True, text=True)
        if res.returncode == 0:
            print(line + " [DELETED]")
        else:
            failed += 1
            print(line + f" [FAILED: {res.stderr.strip()}]")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
