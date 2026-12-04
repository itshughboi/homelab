#!/usr/bin/env bash
# Sets one Gitea Actions secret of this repo. The value comes from stdin (piped) or from a hidden
# prompt; it is never printed and never an argument.
#
#   scripts/gitea-actions-secret.sh NAME                        asks for the value
#   some-command | scripts/gitea-actions-secret.sh NAME         takes the value from the pipe
#
# Only low-power secrets belong in CI: a read-only token, or the token that starts a Semaphore
# task. Anything that can change the lab stays in SOPS, decrypted on Athena
# (ansible/playbooks/ubuntu/tailscale-apply/README.md says why).
# Token: scripts/gitea-lib.sh. Needs curl and jq.
set -euo pipefail
NAME=${1:?usage: gitea-actions-secret.sh NAME}
[[ $NAME =~ ^[A-Z][A-Z0-9_]*$ ]] || { echo "a secret name is upper-case letters, digits and _"; exit 2; }
if [[ -t 0 ]]; then printf 'Value for %s: ' "$NAME" >&2; read -rs VAL; echo >&2; else VAL=$(cat); fi
[[ -n $VAL ]] || { echo "empty value: nothing was set"; exit 1; }
# shellcheck source=scripts/gitea-lib.sh
. "$(dirname "$0")/gitea-lib.sh"
trap 'unset TOK VAL' EXIT
code=$(jq -n --arg v "$VAL" '{data: $v}' | curl -sS -o /dev/null -w '%{http_code}' -X PUT -H "Authorization: token $TOK" -H "Content-Type: application/json" --data-binary @- "$R/actions/secrets/$NAME")
case $code in 201) echo "$NAME: created";; 204) echo "$NAME: updated";; *) echo "$NAME: failed (HTTP $code)"; exit 1;; esac
