#!/usr/bin/env bash
# Sets one value in the Talos Homepage's secret (apps/kubernetes/talos/apps/homepage/
# homepage-env.sops.yaml), for a widget that needs a login: an API key, a token, a password.
# The value comes from stdin (piped) or a hidden prompt; it is never printed and never written to
# disk in plaintext.
#
#   scripts/homepage-secret.sh HOMEPAGE_VAR_TRUENAS_KEY
#   some-command | scripts/homepage-secret.sh HOMEPAGE_VAR_SOMETHING
#
# In services.yaml the value is used as '{{HOMEPAGE_VAR_TRUENAS_KEY}}'. Then commit the file;
# Argo CD applies it, and Homepage reads it at its next start:
#   kubectl --context admin@talos-minipc -n homepage rollout restart deploy/homepage
# Runs on the Mac (it decrypts the file to add the key, so it needs the Mac's age key).
# Needs sops and python3 with PyYAML.
set -euo pipefail
NAME=${1:?usage: homepage-secret.sh HOMEPAGE_VAR_NAME}
[[ $NAME =~ ^HOMEPAGE_(VAR|FILE)_[A-Z0-9_]+$ ]] || { echo "the name must look like HOMEPAGE_VAR_SOMETHING"; exit 2; }
cd "$(dirname "$0")/.."
REL=apps/kubernetes/talos/apps/homepage/homepage-env.sops.yaml
if [[ -t 0 ]]; then printf 'Value for %s: ' "$NAME" >&2; read -rs VAL; echo >&2; else VAL=$(cat); fi
[[ -n $VAL ]] || { echo "empty value: nothing was changed"; exit 1; }
export NAME VAL
NEW=$(sops -d "$REL" | python3 -c '
import base64, os, sys, yaml
d = yaml.safe_load(sys.stdin); d.pop("sops", None)
d["data"][os.environ["NAME"]] = base64.b64encode(os.environ["VAL"].encode()).decode()
print(yaml.safe_dump(d, sort_keys=False))')
unset VAL
printf '%s' "$NEW" | sops --encrypt --input-type yaml --output-type yaml --filename-override "$REL" /dev/stdin > "$REL.new"
unset NEW
mv "$REL.new" "$REL"
echo "set $NAME in $REL - commit it"
