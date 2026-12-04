# shellcheck shell=bash
# Sourced by the scripts/unifi-*.sh that compare a file in git with the controller. Not run on its own.
#
#   unifi_login "$APPLY"     logs in and fills the cookie jar "$JAR" (the caller sets BASE and JAR)
#
# Which account:
#   - UNIFI_USER and UNIFI_PASS set: those.
#   - looking only (no --apply): the read-only account in apps/docker/unifi/.env.sops, with no
#     prompt, where that file can be decrypted (Athena: the hourly drift check). It cannot change
#     anything, so a look can never turn into a write.
#   - --apply, or the file cannot be decrypted (the Mac): asks for the password of the admin
#     account (UNIFI_USER, default homelab-api), hidden, not stored.
# With stdin not a terminal and no login found it fails instead of waiting for a password.
unifi_login() {
  local apply=${1:-} u=${UNIFI_USER:-} p=${UNIFI_PASS:-} env code
  if [[ -z $p && $apply != --apply ]] && env=$(sops -d --input-type dotenv --output-type dotenv apps/docker/unifi/.env.sops 2>/dev/null); then
    u=$(sed -n 's/^UNIFI_USER=//p' <<<"$env"); p=$(sed -n 's/^UNIFI_PASS=//p' <<<"$env")
  fi
  unset env
  if [[ -z $p ]]; then
    [[ -t 0 ]] || { echo "no UniFi login: not a terminal, and no read-only account could be decrypted" >&2; exit 3; }
    u=${UNIFI_USER:-homelab-api}; printf 'Password for %s: ' "$u" >&2; read -rs p; echo >&2
  fi
  code=$(curl -sS -o /dev/null -w '%{http_code}' -c "$JAR" -H 'Content-Type: application/json' -d "$(jq -n --arg u "$u" --arg p "$p" '{username:$u, password:$p}')" "$BASE/api/login")
  [[ $code == 200 ]] || { echo "login failed (HTTP $code)" >&2; exit 3; }
}
# Last line of a compare script: 0 = nothing to change (or changes applied), 1 = the controller
# differs from the file and nothing was changed.
unifi_finish() { # n apply
  if [[ ${2:-} == --apply ]]; then echo "$1 changed."; return 0; fi
  echo "$1 would change. Nothing was changed: run again with --apply."
  [[ $1 == 0 ]]
}
