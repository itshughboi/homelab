#!/usr/bin/env bash
# Links Liftr to Mealie: puts Mealie's API token into Liftr's encrypted secret as MEALIE_TOKEN.
# The token is made in Mealie (your profile, "API Tokens": a login-less machine token is the only
# way in for a client, and Mealie has no way to make one from a script when you sign in with Pocket ID)
# and typed into the hidden prompt, or piped in. It is never printed, never put on a command line.
#
#   scripts/liftr-mealie-token.sh            # hidden prompt
#   pbpaste | scripts/liftr-mealie-token.sh  # from the clipboard
#
# Then commit apps/kubernetes/talos/apps/liftr/liftr-env.sops.yaml and merge: Argo CD applies it
# and Reloader restarts Liftr. Replacing the token later is the same command.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
file=apps/kubernetes/talos/apps/liftr/liftr-env.sops.yaml
[[ -f $file ]] || { echo "no $file"; exit 1; }
if [ -t 0 ]; then read -rsp "Mealie API token: " token; echo; else IFS= read -r token; fi
[[ -n $token ]] || { echo "empty token"; exit 1; }
[[ $token =~ ^[A-Za-z0-9._~+/=-]{20,}$ ]] || { echo "that does not look like a token (letters, digits and . _ - only, 20 or more)"; exit 1; }
new=$(
  sops --decrypt "$file" |
    TOKEN=$token python3 -I -c '
import base64, os, re, sys
text = sys.stdin.read()
value = base64.b64encode(os.environ["TOKEN"].encode()).decode()
text = re.sub(r"(?m)^\s+MEALIE_TOKEN:.*\n", "", text)
text, n = re.subn(r"(?m)^data:\n(?=(\s+))", lambda m: "data:\n" + m.group(1) + "MEALIE_TOKEN: " + value + "\n", text)
if n != 1:
    sys.exit("the secret has no data block")
sys.stdout.write(text)
' |
    sops encrypt --filename-override "$file" --input-type yaml --output-type yaml /dev/stdin
)
unset token
printf '%s\n' "$new" > "$file"
echo "set MEALIE_TOKEN in $file: commit it"
