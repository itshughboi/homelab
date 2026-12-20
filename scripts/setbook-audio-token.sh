#!/usr/bin/env bash
# The token between setbook and its audio worker: a new random one, piped straight into both
# encrypted files. Never printed, never on disk in the clear, never on a command line.
#
#   scripts/setbook-audio-token.sh        (on the Mac, then commit both files)
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
docker_file=apps/docker/audiolab/.env.sops
talos_file=apps/kubernetes/talos/apps/setbook/setbook-env.sops.yaml
[[ -f $talos_file ]] || { echo "no $talos_file"; exit 1; }
token=$(openssl rand -hex 32)

new_talos=$(
  sops --decrypt "$talos_file" |
    TOKEN=$token python3 -I -c '
import base64, os, re, sys
text = sys.stdin.read()
value = base64.b64encode(os.environ["TOKEN"].encode()).decode()
text = re.sub(r"(?m)^\s+AUDIOLAB_TOKEN:.*\n", "", text)
text, n = re.subn(r"(?m)^data:\n(?=(\s+))", lambda m: "data:\n" + m.group(1) + "AUDIOLAB_TOKEN: " + value + "\n", text)
if n != 1:
    sys.exit("the secret has no data block")
sys.stdout.write(text)
' |
    sops encrypt --filename-override "$talos_file" --input-type yaml --output-type yaml /dev/stdin
)
new_docker=$(printf 'AUDIOLAB_TOKEN=%s\n' "$token" |
  sops encrypt --filename-override "$docker_file" --input-type dotenv --output-type dotenv /dev/stdin)
unset token
printf '%s\n' "$new_talos" > "$talos_file"
printf '%s\n' "$new_docker" > "$docker_file"
echo "wrote $docker_file and $talos_file: commit both"
