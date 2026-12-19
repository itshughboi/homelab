#!/usr/bin/env bash
# Does the live configuration still match git? Runs the read-only check of every "config as a
# file" script and reports where live and git disagree. It changes nothing, anywhere.
#
#   scripts/config-drift.sh                    print the result of every check
#   scripts/config-drift.sh --metrics FILE     also write Prometheus metrics to FILE (node
#                                              exporter's textfile collector), for the alerts
#                                              in apps/docker/monitoring/prometheus/rules/drift.yaml
#
# Checks, and the read-only login each one uses (no person, no prompt):
#   unifi-firewall     scripts/unifi-firewall.sh diff      the view-only UniFi account in
#                                                          network/unifi/poller-secrets.sops.yaml
#   tailscale-policy   scripts/tailscale-policy.sh         the read-only Tailscale OAuth client in
#   tailscale-devices  scripts/tailscale-devices.sh        network/tailscale/secrets.sops.yaml
#   tailscale-dns      scripts/tailscale-dns.sh            the same client (needs DNS: Read); skipped
#                                                          until network/tailscale/dns.json exists
#                                                          (made by scripts/tailscale-readonly-secret.sh)
#   unifi-networks, unifi-dhcp, unifi-wifi, unifi-clients   the same read-only UniFi account
#                      (scripts/unifi-<name>.sh without --apply; clients: names and fixed
#                      addresses only)
#   unifi-port-forwards scripts/unifi-portforwards.sh     the same read-only UniFi account: port
#                                                          forwards match network/unifi/port-forwards.tsv
#                                                          (none) and UPnP is off
#   dns-records        scripts/dns-records.sh check        no login: asks BIND for each record in
#                                                          network/dns/hughboi.cc.tsv
#   pve-backup-jobs    scripts/pve-backup-jobs.sh          the check's own SSH key
#   pbs-jobs           scripts/pbs-jobs.sh                 (~/.ssh/homelab-drift_ed25519), which root on
#                                                          the hosts accepts only from Athena and only
#                                                          for the read commands these two send
#                                                          (ansible/playbooks/ubuntu/config-drift)
#   root-tfa           scripts/root-tfa.sh                 the same key: root@pam still has a second
#                                                          factor and recovery keys on Proxmox and PBS
#   opentofu-bootstrap scripts/tofu.sh <folder> drift      the read-only Proxmox token
#   opentofu-vms                                           (opentofu/vms/proxmox-plan.sops.yaml) and the
#   opentofu-talos                                         state on this host: the VMs on pve-srv-1 still
#                                                          match opentofu/bootstrap and opentofu/vms,
#                                                          the Talos VMs and node configs opentofu/talos
#                                                          (its own token until it gets a read-only one).
#                                                          Not pbs (a test VM that is built and thrown
#                                                          away)
# Not checked: scripts/unifi-ports.sh (a one-off change, not a file) and unifi-speedtest.sh.
# Also written, not a drift check: days left until each secret in docs/5-security/rotation.tsv is
# due to be replaced (scripts/secret-rotation.sh prom), for the alert SecretRotationDue.
#
# Needs the age key (it decrypts the two logins in memory), so it runs on Athena: installed as an
# hourly timer by ansible/playbooks/ubuntu/config-drift. Exit code: 0 all in sync, 1 drift
# somewhere, 2 a check could not run.
# Metric: homelab_config_drift{check="..."} 0 in sync, 1 drift, 2 check failed.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 2
METRICS=""; [[ ${1:-} == --metrics ]] && METRICS=${2:?--metrics needs a file}
SECRETS=network/tailscale/secrets.sops.yaml
worst=0; lines=""
record() { # name state detail
  local word=("in sync" "DRIFT" "CHECK FAILED")
  printf '%-18s %s\n' "$1" "${word[$2]}"
  [[ $2 != 0 && -n $3 ]] && sed 's/^/    /' <<<"$3" | head -15
  lines+="homelab_config_drift{check=\"$1\"} $2"$'\n'
  (( $2 > worst )) && worst=$2
  return 0
}

# stdin from /dev/null everywhere: a script that would ask for a password fails instead of waiting.
# One UniFi login for all the checks below (UniFi OS refuses logins that come too fast): scripts/unifi-login.sh.
UNIFI_SESSION_DIR=$(mktemp -d); export UNIFI_SESSION_DIR
out=$(scripts/unifi-firewall.sh diff 2>&1 </dev/null); rc=$?
case $rc in 0) record unifi-firewall 0 "";; 1) record unifi-firewall 1 "$out";; *) record unifi-firewall 2 "$out";; esac

# The other UniFi files: each script, run without --apply, logs in read-only and exits 1 when the
# controller differs from its file. "extra" and "skip" lines are information, not drift.
for c in networks dhcp wifi; do
  out=$(scripts/unifi-$c.sh 2>&1 </dev/null); rc=$?
  case $rc in 0) record "unifi-$c" 0 "";; 1) record "unifi-$c" 1 "$(grep -E '^(set|create|off) ' <<<"$out")";; *) record "unifi-$c" 2 "$out";; esac
done
# Clients: only names and fixed addresses count. A device on the "forget" list that shows up
# again is not a configuration change.
out=$(scripts/unifi-clients.sh 2>&1 </dev/null); rc=$?
if (( rc > 1 )); then record unifi-clients 2 "$out"
elif grep -qE '^(name|add) ' <<<"$out"; then record unifi-clients 1 "$(grep -E '^(name|add) ' <<<"$out")"
else record unifi-clients 0 ""; fi
# Port forwards: none should exist (network/unifi/port-forwards.tsv), and UPnP must stay off.
out=$(scripts/unifi-portforwards.sh 2>&1 </dev/null); rc=$?
case $rc in 0) record unifi-port-forwards 0 "";; 1) record unifi-port-forwards 1 "$out";; *) record unifi-port-forwards 2 "$out";; esac
( JAR=; . scripts/unifi-login.sh; unifi_session_end ) >/dev/null 2>&1; rm -rf "$UNIFI_SESSION_DIR"; unset UNIFI_SESSION_DIR

CID=""; CS=""
if [[ -r $SECRETS ]]; then
  CID=$(sops -d --extract '["tailscale_readonly_client_id"]' "$SECRETS" 2>/dev/null)
  CS=$(sops -d --extract '["tailscale_readonly_client_secret"]' "$SECRETS" 2>/dev/null)
fi
if [[ -z $CID || -z $CS ]]; then
  record tailscale-policy 2 "no read-only Tailscale login: $SECRETS is missing or cannot be decrypted here (scripts/tailscale-readonly-secret.sh)"
  record tailscale-devices 2 "same"
  [[ -r network/tailscale/dns.json ]] && record tailscale-dns 2 "same"
else
  out=$(TAILSCALE_CLIENT_ID=$CID TAILSCALE_CLIENT_SECRET=$CS scripts/tailscale-policy.sh 2>&1 </dev/null)
  if grep -q '^in sync:' <<<"$out"; then record tailscale-policy 0 ""
  elif grep -q '^The live policy differs' <<<"$out"; then record tailscale-policy 1 "$(grep -E '^[-+][^-+]' <<<"$out")"
  else record tailscale-policy 2 "$out"; fi
  out=$(TAILSCALE_DEVICES_CLIENT_ID=$CID TAILSCALE_DEVICES_CLIENT_SECRET=$CS scripts/tailscale-devices.sh 2>&1 </dev/null)
  if grep -q '^in sync:' <<<"$out"; then record tailscale-devices 0 ""
  elif grep -q '^Nothing was changed' <<<"$out"; then record tailscale-devices 1 "$(grep -E 'DIFFER|not on the tailnet' <<<"$out")"
  else record tailscale-devices 2 "$out"; fi
  if [[ -r network/tailscale/dns.json ]]; then
    out=$(TAILSCALE_CLIENT_ID=$CID TAILSCALE_CLIENT_SECRET=$CS scripts/tailscale-dns.sh 2>&1 </dev/null)
    if grep -q '^in sync:' <<<"$out"; then record tailscale-dns 0 ""
    elif grep -q '^The live DNS settings differ' <<<"$out"; then record tailscale-dns 1 "$(grep -E '^[-+][^-+]' <<<"$out")"
    else record tailscale-dns 2 "$out"; fi
  fi
fi
unset CID CS

# DNS records: each record in the file, asked from BIND. Exit 1 = differs, more = could not ask.
if [[ -r network/dns/hughboi.cc.tsv ]]; then
  out=$(scripts/dns-records.sh check 2>&1 </dev/null); rc=$?
  case $rc in 0) record dns-records 0 "";; 1) record dns-records 1 "$(grep -E '^[-+][^-+]' <<<"$out")";; *) record dns-records 2 "$out";; esac
fi

# Proxmox backup jobs (proxmox/backup-jobs.json) and PBS's own jobs (proxmox/pbs-jobs.json): the
# scripts without --apply only read, here with the key that can do nothing but those reads.
# Exit 1 = live differs from the file, more = could not read.
DRIFT_KEY=${DRIFT_KEY:-$HOME/.ssh/homelab-drift_ed25519}
for c in pve-backup-jobs pbs-jobs; do
  out=$(SSH_KEY=$DRIFT_KEY scripts/$c.sh 2>&1 </dev/null); rc=$?
  case $rc in 0) record "$c" 0 "";; 1) record "$c" 1 "$out";; *) record "$c" 2 "$out";; esac
done

# The emergency login root@pam keeps its second factor (set by hand, so "git" here is the rule that
# it must have one). Same key, same exit codes.
out=$(SSH_KEY=$DRIFT_KEY scripts/root-tfa.sh 2>&1 </dev/null); rc=$?
case $rc in 0) record root-tfa 0 "";; 1) record root-tfa 1 "$(grep MISSING <<<"$out")";; *) record root-tfa 2 "$out";; esac

# OpenTofu: a plan per folder (tofu.sh drift: 0 in sync, 1 a change planned, 2 failed). The
# template's Ubuntu image is pinned to one build (opentofu/vms/variables.tf), so a new build from
# Ubuntu does not show here.
for f in bootstrap vms talos; do
  out=$(scripts/tofu.sh "$f" drift 2>&1 </dev/null); rc=$?
  if (( rc == 0 )); then record "opentofu-$f" 0 ""
  elif (( rc == 1 )) && grep -qE '^(Plan:|.*Plan: )' <<<"$out"; then
    record "opentofu-$f" 1 "$(grep -E '^  [-+~!] ' <<<"$out")"
  else record "opentofu-$f" 2 "$(tail -15 <<<"$out")"; fi
done

# Secret rotation: not drift, but read from git on the same hourly run.
rotation=$(scripts/secret-rotation.sh prom 2>/dev/null) || rotation=""
due=$(awk '$2 < 30 {sub(/.*secret="/, ""); sub(/"}.*/, ""); print}' <<<"$rotation" | xargs)
printf '%-18s %s\n' secret-rotation "${due:-nothing due within 30 days}"

if [[ -n $METRICS ]]; then
  # Written straight into the file in one write: the check's user owns the file (the playbook
  # creates it) but not node-exporter's directory, so a temp file next to it is not possible.
  metrics=$({
    echo "# HELP homelab_config_drift 0 = live matches git, 1 = they differ, 2 = the check could not run."
    echo "# TYPE homelab_config_drift gauge"
    printf '%s' "$lines"
    echo "# HELP homelab_config_drift_last_run_timestamp_seconds When scripts/config-drift.sh last finished."
    echo "# TYPE homelab_config_drift_last_run_timestamp_seconds gauge"
    echo "homelab_config_drift_last_run_timestamp_seconds $(date +%s)"
    echo "# HELP homelab_secret_rotation_days_left Days until the secret is due to be replaced (docs/5-security/rotation.tsv); negative = overdue."
    echo "# TYPE homelab_secret_rotation_days_left gauge"
    [[ -n $rotation ]] && printf '%s\n' "$rotation"
  })
  printf '%s\n' "$metrics" > "$METRICS"
fi
exit "$worst"
