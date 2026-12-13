#!/usr/bin/env bash
# tofu.sh <folder> [plan|apply|drift|output] [extra tofu args]: OpenTofu for opentofu/<folder>, with the
# state's secrets, the connection to it and a readable plan taken care of.
#
#   scripts/tofu.sh vms            # plan only: a short summary; the full plan goes to opentofu/vms/tfplan.txt
#   scripts/tofu.sh vms apply      # plan, summary, asks, then applies exactly that plan
#   scripts/tofu.sh vms drift      # plan only, no formatting; exit 0 in sync, 1 drift, 2 failed
#                                  # (scripts/config-drift.sh, hourly on Athena)
#   scripts/tofu.sh talos output talosconfig talos/lab/rendered/talosconfig
#                                  # one output into a file (mode 600), never to the screen
#
# Without a terminal (Semaphore's opentofu template) apply needs TOFU_YES=1 and refuses a plan that
# destroys or replaces anything unless TOFU_ALLOW_DESTROY=1. The Proxmox token comes from SOPS into
# PROXMOX_VE_API_TOKEN: the read-only one for plan and drift where the folder has one.
#
# Folders: vms, talos, pbs keep their state in Postgres on Athena (apps/docker/tofu-state, one schema
# per folder, locked during a run). bootstrap (Athena itself) keeps it in git, as the committed file
# opentofu/bootstrap/terraform.tfstate, staged after every apply. Every state, and every saved plan,
# is encrypted by OpenTofu with state_passphrase from opentofu/backend.sops.yaml (../README.md, State).
#
# The connection: on Athena, Postgres is on localhost:5432. Anywhere else (the Mac) the script opens
# an SSH tunnel to Athena's loopback for the length of the run (host: athena from ~/.ssh/config, or
# TOFU_STATE_SSH=...; local port 15432, or TOFU_STATE_PORT=...) and closes it at the end.
#
# Before planning, the folder's code is formatted (tofu fmt), so CI's format check passes.
#
# The summary: one line per resource that changes, with the action and the settings that change (the
# lists of addresses a VM's guest agent reports are left out: they are information, not changes),
# then the warnings and the "Plan:" line. For every detail: less opentofu/<folder>/tfplan.txt.
#
# Needs: tofu (1.10 or newer), sops (and the age key), jq, ssh.
set -euo pipefail
usage() { echo "usage: $0 <bootstrap|vms|talos|pbs> [plan|apply|drift] [extra tofu args] | <folder> output <name> <file>"; exit 1; }
[[ $# -ge 1 ]] || usage
REPO=$(git rev-parse --show-toplevel)
F=$1; shift
MODE=${1:-plan}; [[ $# -gt 0 ]] && shift
[[ $MODE == plan || $MODE == apply || $MODE == drift || $MODE == output ]] || usage
if [[ $MODE == output ]]; then
  [[ $# -eq 2 ]] || usage
  OUT_NAME=$1; OUT_FILE=$(cd "$(dirname "$2")" && pwd)/$(basename "$2"); set --
fi
# Without a terminal (Semaphore, the drift check) nothing can be asked: apply needs TOFU_YES=1.
INTERACTIVE=false; [[ -t 0 && -t 1 ]] && INTERACTIVE=true
DIR=$REPO/opentofu/$F
[[ -f $DIR/state.tf ]] || { echo "no OpenTofu folder with a state.tf at opentofu/$F"; exit 1; }
for c in tofu sops jq ssh; do command -v $c >/dev/null || { echo "$c not found"; exit 1; }; done
B=$(tput bold 2>/dev/null || true); N=$(tput sgr0 2>/dev/null || true)
SECRETS=$REPO/opentofu/backend.sops.yaml
REMOTE=true; [[ $F == bootstrap ]] && REMOTE=false
# bootstrap's state is a committed file: an apply belongs where it can be committed (the Mac), not
# in Athena's checkout, which follows main and must stay clean.
if [[ $F == bootstrap && $MODE == apply && $(hostname -s) == athena ]]; then
  echo "bootstrap apply runs from the Mac (its state is committed with the change), not on Athena"; exit 1
fi
cd "$DIR"

# 1. The state's secrets, from SOPS into this process's environment only.
TF_VAR_state_passphrase=$(sops -d --extract '["state_passphrase"]' "$SECRETS")
export TF_VAR_state_passphrase

# The Proxmox token, from SOPS into the environment (the provider reads PROXMOX_VE_API_TOKEN), so it
# never lands in the state. Plans and drift checks use the folder's read-only token where there is
# one (proxmox-plan.sops.yaml: scripts/pve-tofu-token.sh --apply vms-plan); apply uses the one that
# may change things. bootstrap shares the tokens of ../vms.
TOKENS=$DIR; [[ $F == bootstrap ]] && TOKENS=$REPO/opentofu/vms
token_file=$TOKENS/proxmox.sops.yaml
[[ $MODE != apply && -f $TOKENS/proxmox-plan.sops.yaml ]] && token_file=$TOKENS/proxmox-plan.sops.yaml
PROXMOX_VE_API_TOKEN=$(sops -d --extract '["api_token"]' "$token_file")
export PROXMOX_VE_API_TOKEN
echo "token: ${token_file#"$REPO"/}"

# 2. The connection to the state database (not for bootstrap).
TUNNEL_PID=
cleanup() { [[ -n $TUNNEL_PID ]] && kill "$TUNNEL_PID" 2>/dev/null; rm -f "$DIR/tfplan"; }
trap cleanup EXIT
if [[ $REMOTE == true ]]; then
  pg_password=$(sops -d --extract '["pg_password"]' "$SECRETS")
  if [[ $(hostname -s) == athena ]]; then
    port=5432
  else
    port=${TOFU_STATE_PORT:-15432}
    ssh -N -o ExitOnForwardFailure=yes -o BatchMode=yes \
      -L "127.0.0.1:$port:127.0.0.1:5432" "${TOFU_STATE_SSH:-athena}" &
    TUNNEL_PID=$!
    for _ in $(seq 1 50); do
      (exec 3<>"/dev/tcp/127.0.0.1/$port") 2>/dev/null && break
      kill -0 "$TUNNEL_PID" 2>/dev/null || { echo "${B}ssh tunnel to ${TOFU_STATE_SSH:-athena} failed${N}"; exit 1; }
      sleep 0.2
    done
  fi
  export PG_CONN_STR="postgres://tofu:$pg_password@127.0.0.1:$port/tofu_state?sslmode=disable"
  unset pg_password
fi

# 3. Format the code the way CI checks it, so a PR never fails on spacing. Only at a terminal: a
#    checkout that follows main (Athena's) must never be changed by a run.
if [[ $INTERACTIVE == true ]]; then
  changed=$(tofu fmt -list=true .)
  [[ -n $changed ]] && echo "fmt: formatted $(echo "$changed" | tr '\n' ' ')(commit with your change)"
fi

# 4. Plan, into a file the apply uses as it is (the plan file is encrypted too).
echo "init: providers (the first run in a folder downloads them, which can take a minute)"
if ! init_out=$(tofu init -input=false 2>&1); then
  echo "${B}tofu init failed:${N}"; echo "$init_out"
  grep -q 'Backend configuration changed' <<<"$init_out" && echo "(a leftover .terraform/ from before the move to Postgres: rm -rf opentofu/$F/.terraform, then run this again)"
  exit 1
fi
if [[ $MODE == output ]]; then
  (umask 077; tofu output -raw "$OUT_NAME" > "$OUT_FILE.part") && mv "$OUT_FILE.part" "$OUT_FILE"
  echo "output $OUT_NAME written to $OUT_FILE (mode 600)"; exit 0
fi
echo "plan: reading the live resources (Talos: every node, over VLAN 30)"
set +e
tofu plan -input=false -no-color -out=tfplan "$@" > tfplan.txt 2>&1
rc=$?
set -e
if (( rc != 0 )); then
  echo "${B}tofu plan failed:${N}"; sed -n '/Error:/,$p' tfplan.txt
  [[ $MODE == drift ]] && exit 2
  exit $rc
fi

# 5. The summary.
echo
echo "${B}Changes in opentofu/$F${N}  (full plan: opentofu/$F/tfplan.txt)"
tofu show -json tfplan | jq -r '
  def noise: test("^(ipv4_addresses|ipv6_addresses|mac_addresses|network_interface_names)$");
  (.resource_changes // [])[]
  | (.change.actions | join("/")) as $a
  | select($a != "no-op" or .change.importing != null)
  | (if $a == "create" then "+ create "
     elif $a == "delete" then "- DESTROY"
     elif ($a | test("delete")) then "! REPLACE"
     elif $a == "update" then "~ change "
     elif $a == "forget" then "- forget  (stays running, no longer managed here)"
     else "  " + $a end) as $verb
  | (if .change.importing != null then " (import)" else "" end) as $imp
  | ((.change.before // {}) as $b | (.change.after // {}) as $n
     | [ ($n | keys[]) | select((noise | not) and $b[.] != $n[.] and $n[.] != null) ]
     | if length > 0 and $a == "update" then ": " + join(", ") else "" end) as $what
  | "  \($verb) \(.address)\($imp)\($what)"'
grep -E '^Warning:' tfplan.txt | sort | uniq -c | sed 's/^/  /' || true
grep -E '^(Plan:|No changes\.)' tfplan.txt | sed "s/^/${B}/; s/\$/${N}/" || true

save_bootstrap() {
  [[ $REMOTE == false ]] || return 0
  if git -C "$REPO" diff --quiet -- "opentofu/$F/terraform.tfstate" 2>/dev/null \
     && git -C "$REPO" ls-files --error-unmatch "opentofu/$F/terraform.tfstate" >/dev/null 2>&1; then
    return 0
  fi
  git -C "$REPO" add "opentofu/$F/terraform.tfstate"
  echo "${B}state: opentofu/$F/terraform.tfstate (encrypted) staged in git: commit it with this change${N}"
}

# drift: 0 = live matches the code, 1 = it doesn't (the summary above says how), for
# scripts/config-drift.sh.
if [[ $MODE == drift ]]; then
  grep -q '^No changes\.' tfplan.txt && exit 0
  exit 1
fi
if [[ $MODE != apply ]]; then
  echo; echo "Nothing applied. To apply this: scripts/tofu.sh $F apply"
  exit 0
fi
# A -refresh-only apply is applied even when nothing changes: it rewrites the state (that is how
# leftovers such as a removed data source leave it).
if grep -q '^No changes\.' tfplan.txt && [[ " $* " != *" -refresh-only "* ]]; then exit 0; fi

# 6. Apply exactly that plan. At a terminal: after a yes. Without one (Semaphore): only with
#    TOFU_YES=1, and never a plan that destroys or replaces something unless TOFU_ALLOW_DESTROY=1.
echo
if [[ $INTERACTIVE == true ]]; then
  read -r -p "Apply this plan? Type yes: " ok
  [[ $ok == yes ]] || { echo "not applied"; exit 1; }
else
  [[ ${TOFU_YES:-} == 1 ]] || { echo "${B}not applied:${N} no terminal to ask, and TOFU_YES=1 not set"; exit 1; }
  if tofu show -json tfplan | jq -e '[(.resource_changes // [])[].change.actions[]] | index("delete")' >/dev/null \
     && [[ ${TOFU_ALLOW_DESTROY:-} != 1 ]]; then
    echo "${B}not applied:${N} the plan destroys or replaces something; run it from the Mac, or again with TOFU_ALLOW_DESTROY=1"; exit 1
  fi
  echo "applying (TOFU_YES=1)"
fi
set +e
tofu apply -input=false tfplan
rc=$?
set -e
save_bootstrap
exit $rc
