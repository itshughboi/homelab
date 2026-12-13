#!/usr/bin/env bash
# TrueNAS custom apps (Docker Compose run by TrueNAS) from storage/truenas/apps/<app>/.
#
#   scripts/truenas-apps.sh                      which apps differ from the repo (reads only)
#   scripts/truenas-apps.sh --apply [app ...]    create or update them (all, or the ones named)
#   scripts/truenas-apps.sh copy-in <app> <ssh-host> <dir>
#                                                copy <dir> from another host into the app's dataset
#                                                (moving an app from Docker; stop it there first).
#                                                The data goes from that host straight to TrueNAS on
#                                                the LAN, not through the Mac: the Mac's agent is
#                                                lent to that host for the one command (SSH_KEY is
#                                                added to the macOS agent if it isn't in it)
#
# An app folder holds compose.yaml and, if needed, secrets.sops.yaml (flat KEY: value, SOPS) and
# files the compose file pulls in. Placeholders in compose.yaml's strings, filled in here so no
# secret is in git in the clear: @secret:KEY@ (from secrets.sops.yaml), @file:NAME@ (that file's
# content), @uid:USER@ and @gid:GROUP@ (looked up on TrueNAS). Top-level x-dataset: the app's
# dataset (storage/truenas/datasets.tsv), where copy-in writes; it is not sent to TrueNAS.
# The diff names what differs, never a value. Exit code without --apply: 0 same, 1 differs, 2 error.
# SSH: TRUENAS_HOST (10.10.10.5), TRUENAS_USER (hughboi), SSH_KEY (~/.ssh/homelab-mac_id_ed25519).
# Needs ssh, jq, base64, python3 with PyYAML, and sops for an app with secrets.
set -euo pipefail
cd "$(git rev-parse --show-toplevel)"
APPS=storage/truenas/apps
HOST=${TRUENAS_HOST:-10.10.10.5}; TUSER=${TRUENAS_USER:-hughboi}
KEY=${SSH_KEY:-$HOME/.ssh/homelab-mac_id_ed25519}
for c in ssh jq base64 python3; do command -v $c >/dev/null || { echo "$c not found"; exit 2; }; done

call() {  # call [-j] <method> [arg...]: midclt on TrueNAS, arguments base64-encoded on the way
  local j="" m a="" x
  if [[ $1 == -j ]]; then j="-j "; shift; fi
  m=$1; shift
  for x in "$@"; do a+=" \"\$(echo $(printf '%s' "$x" | base64 | tr -d '\n') | base64 -d)\""; done
  ssh -n -o BatchMode=yes -o ConnectTimeout=10 -i "$KEY" "$TUSER@$HOST" "midclt call $j$m$a"
}
q() { jq -cn --arg v "$2" "[[\"$1\", \"=\", \$v]]"; }
dataset_of() { python3 -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1])).get("x-dataset", ""))' "$APPS/$1/compose.yaml"; }

# render <app>: the compose file TrueNAS gets, as JSON, placeholders filled.
render() {
  local d=$APPS/$1 ids='{}' secrets='{}' t
  for t in $(grep -oE '@(uid|gid):[A-Za-z0-9_.-]+@' "$d/compose.yaml" | sort -u); do
    t=${t//@/}
    case $t in
      uid:*) v=$(call user.query "$(q username "${t#uid:}")" | jq -r '.[0].uid // empty') ;;
      gid:*) v=$(call group.query "$(q group "${t#gid:}")" | jq -r '.[0].gid // empty') ;;
    esac
    [[ -n $v ]] || { echo "$1: no ${t%%:*} for ${t#*:} on TrueNAS" >&2; return 2; }
    ids=$(jq -c --arg k "$t" --arg v "$v" '. + {($k): $v}' <<<"$ids")
  done
  if [[ -f $d/secrets.sops.yaml ]]; then
    command -v sops >/dev/null || { echo "sops not found" >&2; return 2; }
    secrets=$(sops -d --output-type json "$d/secrets.sops.yaml")
  fi
  IDS=$ids SECRETS=$secrets python3 - "$d" <<'PY'
import json, os, re, sys, yaml
d = sys.argv[1]
ids, secrets = json.loads(os.environ["IDS"]), json.loads(os.environ["SECRETS"])
def fill(s):
    def one(m):
        kind, name = m.group(1), m.group(2)
        if kind == "secret":
            if name not in secrets: sys.exit(f"{d}: no {name} in secrets.sops.yaml")
            return str(secrets[name])
        if kind == "file":
            return open(os.path.join(d, name)).read()
        return ids[f"{kind}:{name}"]
    return re.sub(r"@(secret|file|uid|gid):([A-Za-z0-9_.-]+)@", one, s)
def walk(x):
    if isinstance(x, dict): return {k: walk(v) for k, v in x.items()}
    if isinstance(x, list): return [walk(v) for v in x]
    return fill(x) if isinstance(x, str) else x
c = yaml.safe_load(open(os.path.join(d, "compose.yaml")))
c.pop("x-dataset", None)
print(json.dumps(walk(c), sort_keys=True))
PY
}
# What differs, as paths (never values).
paths_differ() {
  python3 -c '
import json, sys
a, b = json.loads(sys.argv[1]), json.loads(sys.argv[2])
out = []
def cmp(x, y, p):
    if isinstance(x, dict) and isinstance(y, dict):
        for k in sorted(set(x) | set(y)): cmp(x.get(k), y.get(k), f"{p}.{k}" if p else k)
    elif x != y: out.append(p or "(all)")
cmp(a, b, "")
print(", ".join(out[:12]) + (" ..." if len(out) > 12 else ""))' "$1" "$2"
}

if [[ ${1:-} == copy-in ]]; then
  app=${2:?usage: truenas-apps.sh copy-in <app> <ssh-host> <dir>}; src=${3:?ssh host}; dir=${4:?dir on that host}
  ds=$(dataset_of "$app"); [[ -n $ds ]] || { echo "$app: no x-dataset in its compose.yaml"; exit 2; }
  owner=$(awk -F'\t' -v d="$ds" '$1==d {print $3}' storage/truenas/datasets.tsv)
  [[ -n $owner && $owner != - ]] || { echo "$ds: not in storage/truenas/datasets.tsv with an owner"; exit 2; }
  [[ -n $(call pool.dataset.query "$(q id "$ds")" | jq -c '.[0] // empty') ]] || { echo "$ds does not exist: scripts/truenas-datasets.sh --apply"; exit 2; }
  n=$(ssh -n -o BatchMode=yes -i "$KEY" "$TUSER@$HOST" "find $(printf '%q' "/mnt/$ds") -mindepth 1 -maxdepth 1 | wc -l")
  ((n == 0)) || { echo "/mnt/$ds is not empty ($n entries): not copying over it"; exit 2; }
  read -r -p "Is the app stopped on $src (nothing writing to $dir)? [y/N] " ok
  [[ $ok == [yY] ]] || { echo "stop it first"; exit 1; }
  echo "1/3 /mnt/$ds -> $TUSER for the copy"
  call -j filesystem.chown "$(jq -cn --arg p "/mnt/$ds" --arg u "$TUSER" '{path: $p, user: $u, options: {recursive: true}}')" >/dev/null
  echo "2/3 copying $src:$dir straight to TrueNAS (tar over ssh, on the LAN)"
  # The macOS agent (SSH_AUTH_SOCK), not an IdentityAgent from ~/.ssh/config (a password manager's
  # agent may not hold the homelab key): ForwardAgent=<socket> forwards exactly that one.
  [[ -n ${SSH_AUTH_SOCK:-} ]] || { echo "no SSH_AUTH_SOCK: no ssh-agent to lend $src"; exit 2; }
  ssh-add -l 2>/dev/null | grep -qF "$(ssh-keygen -lf "$KEY" | awk '{print $2}')" || ssh-add "$KEY"
  # shellcheck disable=SC2029  # the quoting is for the remote shells, on purpose
  ssh -o BatchMode=yes -o ForwardAgent="$SSH_AUTH_SOCK" "$src" \
    "${SRC_SUDO:+sudo -n }tar -C $(printf '%q' "$dir") -cf - . | ssh -o BatchMode=yes -o StrictHostKeyChecking=accept-new $TUSER@$HOST $(printf '%q' "tar -C $(printf '%q' "/mnt/$ds") --no-same-owner -xf -")"
  echo "3/3 /mnt/$ds -> $owner (recursive)"
  call -j filesystem.chown "$(jq -cn --arg p "/mnt/$ds" --arg u "${owner%%:*}" --arg g "${owner#*:}" '{path: $p, user: $u, group: $g, options: {recursive: true}}')" >/dev/null
  size=$(ssh -n -o BatchMode=yes -i "$KEY" "$TUSER@$HOST" "du -sh $(printf '%q' "/mnt/$ds") | cut -f1")
  echo "copied: $size in /mnt/$ds. Next: scripts/truenas-apps.sh --apply $app"
  exit 0
fi

APPLY=false
if [[ ${1:-} == --apply ]]; then APPLY=true; shift; fi
want=("$@")
if ((${#want[@]} == 0)); then for d in "$APPS"/*/compose.yaml; do want+=("$(basename "$(dirname "$d")")"); done; fi
live_names=$(call app.query | jq -r '.[].name')
changes=0
for app in "${want[@]}"; do
  [[ -f $APPS/$app/compose.yaml ]] || { echo "no $APPS/$app/compose.yaml"; exit 2; }
  new=$(render "$app")
  if ! grep -qxF "$app" <<<"$live_names"; then
    echo "+ create   $app"; ((++changes))
    if $APPLY; then
      call -j app.create "$(jq -cn --arg n "$app" --argjson c "$new" '{app_name: $n, custom_app: true, custom_compose_config: $c}')" >/dev/null
      echo "  created $app"
    fi
    continue
  fi
  cur=$(call app.config "$app" | jq -cS 'del(.["x-dataset"])')
  if [[ $(jq -cS . <<<"$new") == "$cur" ]]; then echo "  ok       $app"; continue; fi
  what=$(paths_differ "$cur" "$new")
  echo "~ update   $app  ($what)"; ((++changes))
  if $APPLY; then
    call -j app.update "$app" "$(jq -cn --argjson c "$new" '{custom_compose_config: $c}')" >/dev/null
    # Always recreate: app.update leaves the old container in place when only an inline config
    # changed, and when the app is crash-looping (TrueNAS counts it as stopped).
    call -j app.redeploy "$app" >/dev/null; echo "  redeployed $app"
    echo "  updated $app"
  fi
  unset new cur
done
if ((changes == 0)); then echo "TrueNAS apps match $APPS."; exit 0; fi
$APPLY || { echo "$changes to change. To do it: scripts/truenas-apps.sh --apply"; exit 1; }
echo "applied. State: midclt call app.query on TrueNAS, or Apps in its web UI."
