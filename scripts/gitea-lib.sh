# shellcheck shell=bash
# Sourced by scripts/gitea-*.sh. Not run on its own.
# Sets API, R (this repo's API base) and TOK, and defines api METHOD PATH [JSON].
# The token: GITEA_TOKEN if set; else the one git already keeps in the macOS keychain for
# gitea.hughboi.cc; else a hidden prompt. It is never printed. Callers end with: unset TOK
API=${GITEA_URL:-https://gitea.hughboi.cc}/api/v1
R=$API/repos/${GITEA_REPO:-hughboi/homelab}
TOK=${GITEA_TOKEN:-}
[[ -n $TOK ]] || TOK=$(printf 'protocol=https\nhost=gitea.hughboi.cc\n\n' | git credential-osxkeychain get 2>/dev/null | sed -n 's/^password=//p' || true)
[[ -n $TOK ]] || { printf 'Gitea API token: ' >&2; read -rs TOK; echo >&2; }
api() { # METHOD PATH [JSON]   (PATH is below the repo, e.g. /issues)
  local a=(-fsS -X "$1" -H "Authorization: token $TOK" -H "Content-Type: application/json")
  [[ -n ${3:-} ]] && a+=(--data-binary "$3")
  curl "${a[@]}" "$R$2"
}
