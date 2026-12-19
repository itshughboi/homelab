#!/usr/bin/env bash
# ntfy senders (audit S-23 step 2): one ntfy user and access token per thing that publishes, from
# apps/docker/ntfy/senders.tsv. Run on the Mac, on a branch; commit what it writes.
#
#   scripts/ntfy-senders.sh               make what is missing, then write every copy below
#   scripts/ntfy-senders.sh rotate NAME   a new token (and password) for one sender, then the same
#   scripts/ntfy-senders.sh check         are the copies in step with the source? (reads only)
#
# Source of truth: ansible/ntfy-senders.sops.yaml, {senders: {<name>: {token, hash}}} (homelab +
# Mac age keys: Ansible on Athena and the Mac read it). A sender is an ntfy user with role "user",
# a random password nobody knows (only its bcrypt hash is kept), write-only access to its topics,
# and one token. Copies written from it:
#   apps/docker/ntfy/.env.sops       NTFY_AUTH_USERS / _ACCESS / _TOKENS: ntfy provisions them at
#                                    start (declarative users; a sender gone from the list is
#                                    deleted, hughboi made by hand is left alone)
#   apps/docker/monitoring/alertmanager/ntfy-token.sops            the central Alertmanager
#   apps/kubernetes/talos/platform/alertmanager-receivers.sops.yaml  key ntfy-token, the Talos one
#   Gitea Actions secret NTFY_TOKEN                                the "ci" token, for workflows
# Everything else reads the source file itself when it runs (Ansible: group_vars/all.yaml
# ntfy_token; merge-watch and scheduled-jobs on Athena; talos/lab scripts on the Mac).
# Values pass through memory and sops only: never printed, never written in plain text.
# Needs sops, jq, openssl and htpasswd (macOS has it), and for the Gitea secret scripts/gitea-lib.sh.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
LIST=apps/docker/ntfy/senders.tsv
SRC=ansible/ntfy-senders.sops.yaml
ENV=apps/docker/ntfy/.env.sops
AM=apps/docker/monitoring/alertmanager/ntfy-token.sops
K8S=apps/kubernetes/talos/platform/alertmanager-receivers.sops.yaml
MODE=${1:-make}; ROT=${2:-}
case $MODE in make|check) ;; rotate) [[ -n $ROT ]] || { echo "usage: ntfy-senders.sh rotate NAME"; exit 2; } ;;
  *) sed -n '2,24p' "$0" | sed 's/^# \{0,1\}//'; exit 2 ;; esac
for c in sops jq openssl htpasswd; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done

names=(); topics=()
while IFS=$'\t' read -r n t _ || [[ -n ${n:-} ]]; do
  [[ -z $n || $n == \#* ]] && continue
  [[ $n =~ ^[a-z][a-z0-9-]*$ ]] || { echo "$LIST: bad sender name '$n'"; exit 2; }
  [[ $t =~ ^[A-Za-z0-9_*-]+$ ]] || { echo "$LIST: bad topic pattern '$t' for $n"; exit 2; }
  names+=("$n"); topics+=("$t")
done < "$LIST"
((${#names[@]})) || { echo "$LIST lists no sender"; exit 2; }
[[ -z $ROT ]] || printf '%s\n' "${names[@]}" | grep -qxF "$ROT" || { echo "$ROT is not in $LIST"; exit 2; }

src='{"senders":{}}'
[[ -f $SRC ]] && src=$(sops -d --output-type json "$SRC")
trap 'unset src env pw' EXIT

if [[ $MODE == check ]]; then
  bad=0
  for n in "${names[@]}"; do jq -e --arg n "$n" '.senders[$n].token' <<<"$src" >/dev/null || { echo "missing in $SRC: $n"; bad=1; }; done
  want=$(jq -r '.senders | keys[]' <<<"$src" | sort | tr '\n' ' ')
  have=$(sops -d --extract '["NTFY_AUTH_TOKENS"]' --input-type dotenv "$ENV" 2>/dev/null | tr -d "'" | tr ',' '\n' | cut -d: -f1 | sort | tr '\n' ' ' || true)
  [[ $want == "$have" ]] || { echo "$ENV is behind $SRC (has: ${have:-nothing}; should have: $want)"; bad=1; }
  ((bad)) && { echo "run scripts/ntfy-senders.sh"; exit 1; }
  echo "ntfy senders: source and copies agree (${#names[@]} senders)"; exit 0
fi

newtoken() { printf 'tk_%s' "$(openssl rand -hex 15 | cut -c1-29)"; }   # 32 characters, as ntfy wants
newhash() {   # bcrypt of a random password that is thrown away; ntfy wants the $2a$ spelling
  openssl rand -base64 24 | htpasswd -niBC 10 x | cut -d: -f2- | sed 's/^\$2y\$/$2a$/'
}
made=()
for n in "${names[@]}"; do
  if [[ $n == "$ROT" ]] || ! jq -e --arg n "$n" '.senders[$n].token' <<<"$src" >/dev/null; then
    src=$(jq -c --arg n "$n" --arg t "$(newtoken)" --arg h "$(newhash)" '.senders[$n] = {token: $t, hash: $h}' <<<"$src")
    made+=("$n")
  fi
done
# A sender gone from the list goes from the source too (and from ntfy with the next deploy).
for n in $(jq -r '.senders | keys[]' <<<"$src"); do
  printf '%s\n' "${names[@]}" | grep -qxF "$n" || { src=$(jq -c --arg n "$n" 'del(.senders[$n])' <<<"$src"); echo "removed: $n"; }
done

printf '%s' "$src" | sops --encrypt --input-type json --output-type yaml --filename-override "$SRC" /dev/stdin > "$SRC.new"
mv "$SRC.new" "$SRC"

# The server's provisioning, single-quoted so Docker Compose takes the bcrypt $ signs literally.
users=""; access=""; tokens=""
for i in "${!names[@]}"; do
  n=${names[$i]}
  users+="${users:+,}$n:$(jq -r --arg n "$n" '.senders[$n].hash' <<<"$src"):user"
  access+="${access:+,}$n:${topics[$i]}:wo"
  tokens+="${tokens:+,}$n:$(jq -r --arg n "$n" '.senders[$n].token' <<<"$src"):$n"
done
env=$(printf "NTFY_AUTH_USERS='%s'\nNTFY_AUTH_ACCESS='%s'\nNTFY_AUTH_TOKENS='%s'\n" "$users" "$access" "$tokens")
printf '%s' "$env" | sops --encrypt --input-type dotenv --output-type dotenv --filename-override "$ENV" /dev/stdin > "$ENV.new"
mv "$ENV.new" "$ENV"

tok() { jq -j --arg n "$1" '.senders[$n].token' <<<"$src"; }   # no newline: it goes into headers
if printf '%s\n' "${names[@]}" | grep -qxF alertmanager; then
  tok alertmanager | sops --encrypt --input-type binary --output-type json --filename-override "$AM" /dev/stdin > "$AM.new"
  mv "$AM.new" "$AM"
  # The Secret's data gets the token base64-encoded; decrypted to memory, changed, encrypted again.
  sops -d --output-type json "$K8S" | jq -c --arg v "$(tok alertmanager | base64 | tr -d '\n')" '.data["ntfy-token"] = $v' \
    | sops --encrypt --input-type json --output-type yaml --filename-override "$K8S" /dev/stdin > "$K8S.new"
  mv "$K8S.new" "$K8S"
fi
if printf '%s\n' "${names[@]}" | grep -qxF ci; then
  tok ci | scripts/gitea-actions-secret.sh NTFY_TOKEN
fi

echo "ntfy senders: ${#names[@]} (new or rotated: ${made[*]:-none})"
echo "Commit: $SRC $ENV $AM $K8S. ntfy takes the users at its next deploy (the merge)."
