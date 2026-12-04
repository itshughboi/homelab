#!/usr/bin/env bash
# sops-set.sh <service> KEY : set (add or replace) one key in apps/docker/<service>/.env.sops.
# The value comes from stdin (piped) or a hidden prompt; it's never printed or written to disk in
# plaintext. Runs where the private age key is (Athena for apps/docker/), because changing an
# existing file means decrypting it. For a brand-new .env.sops use sops-new.sh (any machine).
#
#   scripts/sops-set.sh vaultwarden SSO_CLIENT_SECRET            # prompts
#   some-command | scripts/sops-set.sh vaultwarden SSO_CLIENT_SECRET
set -euo pipefail
svc=${1:?usage: sops-set.sh <service> KEY}; key=${2:?usage: sops-set.sh <service> KEY}
cd "$(git rev-parse --show-toplevel)"
rel="apps/docker/$svc/.env.sops"
[ -f "$rel" ] || { echo "no $rel (use sops-new.sh)"; exit 1; }
[[ $key =~ ^[A-Z_][A-Z0-9_]*$ ]] || { echo "bad key name: $key"; exit 1; }
if [ -t 0 ]; then read -rsp "$key: " val; echo; else IFS= read -r val; fi
[ -n "$val" ] || { echo "empty value"; exit 1; }
export KEY="$key" VAL="$val"; unset val
new=$(sops --decrypt --input-type dotenv --output-type dotenv "$rel" | python3 -c '
import os, sys
k, v = os.environ["KEY"], os.environ["VAL"]
out, done = [], False
for line in sys.stdin.read().splitlines():
    if line.split("=", 1)[0] == k:
        out.append(f"{k}={v}"); done = True
    else:
        out.append(line)
if not done: out.append(f"{k}={v}")
print("\n".join(out))')
unset VAL
printf '%s\n' "$new" | sops --encrypt --input-type dotenv --output-type dotenv --filename-override "$rel" /dev/stdin > "$rel.new"
unset new
mv "$rel.new" "$rel"
echo "set $key in $rel - commit it"
