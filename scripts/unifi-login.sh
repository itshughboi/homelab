# shellcheck shell=bash
# Sourced by every scripts/unifi-*.sh. Not run on its own. It knows the two kinds of controller, so
# the scripts do not have to:
#
#   legacy   the standalone Network application (retired, apps/docker/_sunset/unifi): login at /api/login, the API at
#            the root
#   os       UniFi OS Server (the unifi VM, ansible/playbooks/ubuntu/setup-unifi): login at
#            /api/auth/login, the same Network API under /proxy/network, and every change needs the
#            X-CSRF-Token the login hands out
#
#   unifi_login "$APPLY"     finds the account (below), then unifi_session
#   unifi_session USER PASS  works out the kind, logs in, fills the cookie jar "$JAR". The caller sets
#                            BASE (the controller's address) and JAR first. Afterwards BASE is the
#                            root of the Network API on either kind, so "$BASE/api/s/default/..." and
#                            "$BASE/v2/api/site/..." are right on both.
#   uc ...                   curl, plus what this controller needs (the token; -k when asked). Every
#                            call to the controller goes through it.
#   unifi_logout             ends the session
#
# Which controller: UNIFI_URL (default https://unifi.hughboi.cc, through Traefik). Another one for a
# single run, for example the server directly, past Traefik (its own certificate is self-signed):
#   UNIFI_URL=https://10.10.10.13:11443 UNIFI_INSECURE=1 scripts/unifi-networks.sh
# Several scripts in one run (scripts/config-drift.sh): UniFi OS refuses logins that come too fast
# (HTTP 429 after a handful within a few minutes), so the caller exports UNIFI_SESSION_DIR, an empty
# private directory. The first script logs in and leaves the session there, the rest reuse it and
# none of them logs out; the caller ends it with unifi_session_end. For runs that only read.
# The kind is detected (UniFi OS answers its front page, the old controller redirects to /manage);
# UNIFI_KIND=os or legacy sets it by hand.
#
# Which account:
#   - UNIFI_USER and UNIFI_PASS set: those.
#   - looking only (no --apply): the view-only account in network/unifi/poller-secrets.sops.yaml, with no
#     prompt, where that file can be decrypted (Athena: the hourly drift check). It cannot change
#     anything, so a look can never turn into a write.
#   - --apply, or the file cannot be decrypted (the Mac): asks for the password of the admin
#     account (UNIFI_USER, default homelab-api), hidden, not stored.
# With stdin not a terminal and no login found it fails instead of waiting for a password.
UNIFI_CURL=(); UNIFI_KIND=${UNIFI_KIND:-}; UNIFI_HOST=
# ${arr[@]+...}: an empty array is "unbound" under set -u in the bash 3.2 that macOS ships.
uc() { curl ${UNIFI_CURL[@]+"${UNIFI_CURL[@]}"} "$@"; }
unifi_session() { # user password
  local u=$1 p=$2 code hdr csrf=
  UNIFI_HOST=${BASE%/}
  [[ ${UNIFI_INSECURE:-} == 1 ]] && UNIFI_CURL+=(-k)
  if [[ -n ${UNIFI_SESSION_DIR:-} ]]; then
    JAR=$UNIFI_SESSION_DIR/jar
    if [[ -s $UNIFI_SESSION_DIR/kind && $(cat "$UNIFI_SESSION_DIR/host" 2>/dev/null) == "$UNIFI_HOST" ]]; then   # a session an earlier script left
      UNIFI_KIND=$(cat "$UNIFI_SESSION_DIR/kind"); csrf=$(cat "$UNIFI_SESSION_DIR/csrf" 2>/dev/null)
      [[ -n $csrf ]] && UNIFI_CURL+=(-H "X-CSRF-Token: $csrf")
      [[ $UNIFI_KIND == os ]] && BASE=$UNIFI_HOST/proxy/network
      return 0
    fi
  fi
  if [[ -z $UNIFI_KIND ]]; then
    code=$(uc -sS -o /dev/null -m 15 -w '%{http_code}' "$UNIFI_HOST/" 2>/dev/null) || code=000
    case $code in
      200) UNIFI_KIND=os ;;
      30?) UNIFI_KIND=legacy ;;
      *) echo "cannot tell what kind of controller $UNIFI_HOST is (its front page answered HTTP $code); set UNIFI_KIND=os or legacy" >&2; return 3 ;;
    esac
  fi
  if [[ $UNIFI_KIND == os ]]; then
    hdr=$(mktemp)
    code=$(uc -sS -o /dev/null -D "$hdr" -w '%{http_code}' -c "$JAR" -H 'Content-Type: application/json' -d "$(jq -n --arg u "$u" --arg p "$p" '{username:$u, password:$p}')" "$UNIFI_HOST/api/auth/login") || code=000
    csrf=$(tr -d '\r' < "$hdr" | awk -F': ' 'tolower($1) == "x-csrf-token" || tolower($1) == "x-updated-csrf-token" { v = $2 } END { print v }'); rm -f "$hdr"
    [[ $code == 200 ]] || { echo "login failed (HTTP $code, UniFi OS at $UNIFI_HOST)" >&2; return 3; }
    # Some versions only carry the token inside the session cookie (a JWT): read it from there.
    [[ -n $csrf ]] || csrf=$(awk '$6 == "TOKEN" { print $7 }' "$JAR" | cut -d. -f2 | tr '_-' '/+' | jq -Rr 'try (@base64d | fromjson | .csrfToken // empty) catch empty' 2>/dev/null)
    [[ -n $csrf ]] && UNIFI_CURL+=(-H "X-CSRF-Token: $csrf")
    BASE=$UNIFI_HOST/proxy/network
  else
    code=$(uc -sS -o /dev/null -w '%{http_code}' -c "$JAR" -H 'Content-Type: application/json' -d "$(jq -n --arg u "$u" --arg p "$p" '{username:$u, password:$p}')" "$UNIFI_HOST/api/login") || code=000
    [[ $code == 200 ]] || { echo "login failed (HTTP $code)" >&2; return 3; }
  fi
  if [[ -n ${UNIFI_SESSION_DIR:-} ]]; then
    printf '%s\n' "$UNIFI_HOST" > "$UNIFI_SESSION_DIR/host"; printf '%s\n' "$csrf" > "$UNIFI_SESSION_DIR/csrf"; printf '%s\n' "$UNIFI_KIND" > "$UNIFI_SESSION_DIR/kind"
  fi
}
unifi_logout() {
  [[ -n ${JAR:-} && -n $UNIFI_HOST ]] || return 0
  [[ -z ${UNIFI_SESSION_DIR:-} || ${1:-} == --end ]] || return 0   # a shared session: the caller ends it
  if [[ $UNIFI_KIND == os ]]; then uc -sS -o /dev/null -b "$JAR" -X POST "$UNIFI_HOST/api/auth/logout" 2>/dev/null
  else uc -sS -o /dev/null -b "$JAR" -X POST "$UNIFI_HOST/api/logout" 2>/dev/null; fi
  return 0
}
unifi_session_end() { # ends the session the scripts shared and removes it (the caller of UNIFI_SESSION_DIR)
  [[ -n ${UNIFI_SESSION_DIR:-} && -s $UNIFI_SESSION_DIR/kind ]] || return 0
  BASE=$(cat "$UNIFI_SESSION_DIR/host"); unifi_session "" "" && unifi_logout --end
  rm -f "$UNIFI_SESSION_DIR"/{jar,host,csrf,kind}; rmdir "$UNIFI_SESSION_DIR" 2>/dev/null; return 0
}
unifi_login() {
  local apply=${1:-} u=${UNIFI_USER:-} p=${UNIFI_PASS:-} env
  if [[ -n ${UNIFI_SESSION_DIR:-} && -s $UNIFI_SESSION_DIR/kind && $apply != --apply ]]; then unifi_session "" ""; return; fi
  if [[ -z $p && $apply != --apply ]] && env=$(sops -d --output-type json network/unifi/poller-secrets.sops.yaml 2>/dev/null); then
    u=$(jq -r .unifi_poller_user <<<"$env"); p=$(jq -r .unifi_poller_password <<<"$env")
  fi
  unset env
  if [[ -z $p ]]; then
    [[ -t 0 ]] || { echo "no UniFi login: not a terminal, and no read-only account could be decrypted" >&2; exit 3; }
    u=${UNIFI_USER:-homelab-api}; printf 'Password for %s: ' "$u" >&2; read -rs p; echo >&2
  fi
  unifi_session "$u" "$p" || exit 3
}
# Last line of a compare script: 0 = nothing to change (or changes applied), 1 = the controller
# differs from the file and nothing was changed.
unifi_finish() { # n apply
  if [[ ${2:-} == --apply ]]; then echo "$1 changed."; return 0; fi
  echo "$1 would change. Nothing was changed: run again with --apply."
  [[ $1 == 0 ]]
}
