#!/usr/bin/env bash
# ansible-drift.sh: do the hosts still match their playbooks? Starts the Semaphore template
# ansible-drift (ansible/playbooks/ubuntu/drift-check: config playbooks with --check --diff, never
# applied) and turns each host's PLAY RECAP into a metric for the ConfigDrift alerts (#481):
#
#   homelab_config_drift{check="ansible-<host>"}   0 in sync, 1 a task would change something,
#                                                  2 the host failed or was unreachable
#   homelab_config_drift{check="ansible-run"}      2 when the run itself failed. A playbook with
#                                                  serial: 1 stops the whole run when a host is
#                                                  unreachable, so later hosts get no result at all
#   homelab_ansible_drift_last_run_timestamp_seconds
#
#   scripts/ansible-drift.sh                     run, print the recap and what it found
#   scripts/ansible-drift.sh --metrics FILE      also write the metrics (node exporter's textfile dir)
#
# Runs on Athena from a nightly timer installed by ansible/playbooks/ubuntu/config-drift. The full
# task log (with the --diff of every would-be change) is kept in ~/.local/state/ansible-drift/last.log;
# Semaphore's task history has it too. The Semaphore token is merge-watch's
# (ansible/semaphore/merge-watch.sops.yaml), decrypted here and sent over Athena's loopback only.
# Exit: 0 all in sync, 1 drift somewhere, 2 the run or a host failed. Needs curl, jq, sops.
set -uo pipefail
(( BASH_VERSINFO[0] >= 4 )) || { echo "needs bash 4+ (associative arrays)"; exit 2; }
cd "$(dirname "$0")/.." || exit 2
METRICS=""
[[ ${1:-} == --metrics ]] && METRICS=${2:?--metrics needs a file}

export SEMAPHORE_URL=${SEMAPHORE_URL:-http://127.0.0.1:3001}
if [[ -z ${SEMAPHORE_API_TOKEN:-} ]]; then
  SEMAPHORE_API_TOKEN=$(sops -d --extract '["semaphore_api_token"]' ansible/semaphore/merge-watch.sops.yaml) || exit 2
fi
export SEMAPHORE_API_TOKEN
trap 'unset SEMAPHORE_API_TOKEN' EXIT

STATE=${XDG_STATE_HOME:-$HOME/.local/state}/ansible-drift
mkdir -p "$STATE"
bash scripts/semaphore-run.sh ansible-drift --show 5000 > "$STATE/last.log" 2>&1
run_rc=$?

# PLAY RECAP lines: "athena : ok=12 changed=0 unreachable=0 failed=0 skipped=3 rescued=0 ignored=0"
declare -A state=()
while read -r host changed unreachable failed; do
  if (( changed > 0 )); then s=1          # drift, even if a check after it then failed
  elif (( unreachable > 0 || failed > 0 )); then s=2
  else s=0; fi
  # a host appears once per play: keep the worst
  (( s > ${state[$host]:-0} )) && state[$host]=$s || state[$host]=${state[$host]:-$s}
done < <(sed -E 's/\x1b\[[0-9;]*m//g' "$STATE/last.log" |
         sed -nE 's/^[[:space:]]*([A-Za-z0-9._-]+)[[:space:]]+:[[:space:]]+ok=[0-9]+[[:space:]]+changed=([0-9]+)[[:space:]]+unreachable=([0-9]+)[[:space:]]+failed=([0-9]+).*$/\1 \2 \3 \4/p')

worst=0
if (( ${#state[@]} == 0 )); then
  echo "no PLAY RECAP in the task log (the template failed to start?): see $STATE/last.log"
  worst=2
fi
for h in $(printf '%s\n' "${!state[@]}" | sort); do
  word=("in sync" "DRIFT" "CHECK FAILED")
  printf '%-20s %s\n' "$h" "${word[${state[$h]}]}"
  (( state[$h] > worst )) && worst=${state[$h]}
done
(( run_rc != 0 && worst == 0 )) && worst=2

if [[ -n $METRICS ]]; then
  # The file is created by the config-drift playbook, owned by the user this runs as (the textfile
  # folder is root's): built first, then written in one go, like scripts/config-drift.sh. The HELP
  # line is config-drift.sh's word for word: node exporter refuses one metric with two HELP texts.
  metrics=$(
    echo "# HELP homelab_config_drift 0 = live matches git, 1 = they differ, 2 = the check could not run."
    echo "# TYPE homelab_config_drift gauge"
    for h in "${!state[@]}"; do echo "homelab_config_drift{check=\"ansible-$h\"} ${state[$h]}"; done
    echo "homelab_config_drift{check=\"ansible-run\"} $(( run_rc == 0 ? 0 : 2 ))"
    echo "# HELP homelab_ansible_drift_last_run_timestamp_seconds When scripts/ansible-drift.sh last finished."
    echo "# TYPE homelab_ansible_drift_last_run_timestamp_seconds gauge"
    echo "homelab_ansible_drift_last_run_timestamp_seconds $(date +%s)"
  )
  printf '%s\n' "$metrics" > "$METRICS" || { echo "cannot write $METRICS (run the config-drift playbook)"; exit 2; }
fi
(( worst == 1 )) && echo "drift: the --diff of each change is in $STATE/last.log (and Semaphore's task history)"
exit "$worst"
