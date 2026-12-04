#!/usr/bin/env bash
# talos-stress.sh - cluster-agnostic stress + chaos test for Talos Linux Kubernetes clusters.
#
# Points at whatever TALOSCONFIG / KUBECONFIG (or --talosconfig/--kubeconfig/--*-context)
# you give it. Nodes, roles and IPs are discovered from Kubernetes; nothing is lab-specific.
#
#   ./talos-stress.sh                       # safe tests only (no node disruption)
#   ./talos-stress.sh chaos                 # node reboot/crash tests (asks for confirmation)
#   ./talos-stress.sh all --yes             # everything, no prompt (CI / scripted)
#   ./talos-stress.sh worker-crash --power-off-cmd 'ssh root@pve qm stop {vmid}' ...
#
# Run with --help for all options. Requires bash 5, kubectl, talosctl, jq.
set -uo pipefail

VERSION="1.0.0"

# ── Defaults (all overridable by flags or env) ────────────────────────────────
NS="${STRESS_NAMESPACE:-talos-stress}"
REPORT_DIR="${STRESS_REPORT_DIR:-./stress-reports}"
REPLICAS_PER_WORKER=10      # schedule test: pause pods per schedulable node
API_OBJECTS=200             # api test: ConfigMaps created in parallel
API_PARALLEL=20
CHURN_ROUNDS=3              # churn test: rolling restarts
STRESS_DURATION=120         # resources test: seconds of CPU+memory load
STRESS_CPU_PCT=80           # % of each worker's allocatable CPU to burn
STRESS_MEM_PCT=60           # % of each worker's allocatable memory to fill
NODE_TIMEOUT=900            # max seconds to wait for a node to come back
POWER_HOLD=60               # seconds a node stays powered off with --power-off-cmd
TARGET=""                   # force a specific node for chaos tests
POWER_OFF_CMD=""            # e.g. 'ssh root@pve qm stop {vmid}'  ({name} {ip} {vmid})
POWER_ON_CMD=""             # e.g. 'ssh root@pve qm start {vmid}'
VMID_MAP=""                 # e.g. 'cp1=801,cp2=802' for the {vmid} placeholder
YES=0
KEEP=0
FORCE=0
KUBE_ARGS=()
TALOS_ARGS=()

IMG_PAUSE="${IMG_PAUSE:-registry.k8s.io/pause:3.10}"
IMG_WEB="${IMG_WEB:-nginxinc/nginx-unprivileged:1-alpine}"
IMG_CURL="${IMG_CURL:-curlimages/curl:8.23.0}"
IMG_STRESS="${IMG_STRESS:-colinianking/stress-ng:9beb21e28c727a5e02572ee2031977f23587d7e7}"

SAFE_TESTS="api schedule churn network resources"
CHAOS_TESTS="worker-reboot worker-crash cp-reboot cp-crash"

usage() {
  cat <<EOF
talos-stress.sh $VERSION - stress + chaos test any Talos Kubernetes cluster

Usage: $0 [tests...] [options]

Tests (default: safe):
  safe            api schedule churn network resources   (no node disruption)
  chaos           worker-reboot worker-crash cp-reboot cp-crash
  all             safe + chaos
  api             parallel object create/list/delete, API latency
  schedule        scale pause pods to N per node, time to Running and back to 0
  churn           repeated rolling restarts, check for stuck pods
  network         DNS + Service + pod-to-pod across every node
  resources       burn CPU/memory on every worker; watch API, canary, evictions
  worker-reboot   graceful drain + reboot of one worker  (maintenance scenario)
  worker-crash    ungraceful loss of one worker          (failure scenario)
  cp-reboot       graceful reboot of one control plane   (prefers the API VIP holder)
  cp-crash        ungraceful loss of one control plane

Cluster selection:
  --kubeconfig PATH      --kube-context NAME
  --talosconfig PATH     --talos-context NAME
  (default: KUBECONFIG / TALOSCONFIG env, then each tool's default)

Options:
  --namespace NAME       scratch namespace (default: $NS, deleted afterwards)
  --target NODE          node name to use for chaos tests
  --power-off-cmd CMD    real power-off for *-crash tests; placeholders {name} {ip} {vmid}
  --power-on-cmd CMD     matching power-on (required with --power-off-cmd)
  --vmid-map MAP         node=vmid pairs for {vmid}, e.g. cp1=801,w1=804
  --power-hold SECS      how long the node stays off (default: $POWER_HOLD)
  --replicas-per-node N  schedule test density (default: $REPLICAS_PER_WORKER)
  --api-objects N        api test object count (default: $API_OBJECTS)
  --stress-duration S    resources test length (default: $STRESS_DURATION)
  --stress-cpu PCT       resources test CPU load per worker (default: $STRESS_CPU_PCT)
  --stress-mem PCT       resources test memory fill per worker (default: $STRESS_MEM_PCT)
  --report-dir DIR       where the markdown report goes (default: $REPORT_DIR)
  --keep                 keep the scratch namespace for inspection
  --force                run chaos even if the cluster is not fully HA
  --yes                  skip the confirmation prompt for chaos tests
  -h, --help

Without --power-off-cmd, *-crash tests use 'talosctl reboot --mode force' (no drain,
no graceful shutdown). That is close to a crash, but a real power cut also drops the
node off the network instantly - use the hook to test that.

Images can be overridden for private registries: IMG_PAUSE IMG_WEB IMG_CURL IMG_STRESS
EOF
}

# ── Output helpers ────────────────────────────────────────────────────────────
if [[ -t 1 ]]; then C_B=$'\e[1m'; C_G=$'\e[32m'; C_Y=$'\e[33m'; C_R=$'\e[31m'; C_D=$'\e[2m'; C_0=$'\e[0m'
else C_B=""; C_G=""; C_Y=""; C_R=""; C_D=""; C_0=""; fi
log()  { printf '%s[%s]%s %s\n' "$C_D" "$(date +%H:%M:%S)" "$C_0" "$*"; }
hdr()  { printf '\n%s== %s ==%s\n' "$C_B" "$*" "$C_0"; }
warn() { printf '%s[%s] WARN%s %s\n' "$C_Y" "$(date +%H:%M:%S)" "$C_0" "$*"; }
die()  { printf '%sERROR:%s %s\n' "$C_R" "$C_0" "$*" >&2; exit 1; }

now_ms() { echo $(( ${EPOCHREALTIME/./} / 1000 )); }
secs()   { awk -v ms="$1" 'BEGIN{printf "%.1f", ms/1000}'; }
utc()    { date -u +%Y-%m-%dT%H:%M:%SZ; }

k() { kubectl "${KUBE_ARGS[@]}" "$@"; }
t() { talosctl "${TALOS_ARGS[@]}" "$@"; }

RESULTS=()   # "test|PASS/FAIL/WARN/SKIP|summary"
DETAILS=()   # markdown lines for the report
record() {
  local name=$1 status=$2 summary=$3 color=$C_G
  [[ $status == FAIL ]] && color=$C_R
  [[ $status == WARN || $status == SKIP ]] && color=$C_Y
  RESULTS+=("$name|$status|$summary")
  printf '%s%-14s %-4s%s %s\n' "$color" "$name" "$status" "$C_0" "$summary"
}
detail() { local line; for line in "$@"; do DETAILS+=("$line"); done; }

# ── Args ──────────────────────────────────────────────────────────────────────
TESTS=()
# shellcheck disable=SC2206  # SAFE_TESTS/CHAOS_TESTS are fixed space-separated word lists
while [[ $# -gt 0 ]]; do
  case $1 in
    -h|--help) usage; exit 0 ;;
    --kubeconfig)      KUBE_ARGS+=(--kubeconfig "$2"); shift ;;
    --kube-context)    KUBE_ARGS+=(--context "$2"); shift ;;
    --talosconfig)     TALOS_ARGS+=(--talosconfig "$2"); shift ;;
    --talos-context)   TALOS_ARGS+=(--context "$2"); shift ;;
    --namespace)       NS=$2; shift ;;
    --target)          TARGET=$2; shift ;;
    --power-off-cmd)   POWER_OFF_CMD=$2; shift ;;
    --power-on-cmd)    POWER_ON_CMD=$2; shift ;;
    --vmid-map)        VMID_MAP=$2; shift ;;
    --power-hold)      POWER_HOLD=$2; shift ;;
    --replicas-per-node) REPLICAS_PER_WORKER=$2; shift ;;
    --api-objects)     API_OBJECTS=$2; shift ;;
    --stress-duration) STRESS_DURATION=$2; shift ;;
    --stress-cpu)      STRESS_CPU_PCT=$2; shift ;;
    --stress-mem)      STRESS_MEM_PCT=$2; shift ;;
    --report-dir)      REPORT_DIR=$2; shift ;;
    --keep)  KEEP=1 ;;
    --force) FORCE=1 ;;
    --yes)   YES=1 ;;
    safe)  TESTS+=($SAFE_TESTS) ;;
    chaos) TESTS+=($CHAOS_TESTS) ;;
    all)   TESTS+=($SAFE_TESTS $CHAOS_TESTS) ;;
    api|schedule|churn|network|resources|worker-reboot|worker-crash|cp-reboot|cp-crash) TESTS+=("$1") ;;
    *) die "unknown argument: $1 (see --help)" ;;
  esac
  shift
done
# shellcheck disable=SC2206
[[ ${#TESTS[@]} -eq 0 ]] && TESTS=($SAFE_TESTS)
[[ -n $POWER_OFF_CMD && -z $POWER_ON_CMD ]] && die "--power-off-cmd needs --power-on-cmd"
wants_chaos() { local x; for x in "${TESTS[@]}"; do [[ " $CHAOS_TESTS " == *" $x "* ]] && return 0; done; return 1; }

# ── Preflight ─────────────────────────────────────────────────────────────────
(( BASH_VERSINFO[0] >= 5 )) || die "bash 5+ required (macOS: brew install bash)"
for bin in kubectl talosctl jq awk; do command -v $bin >/dev/null || die "$bin not found"; done

hdr "Preflight"
KCTX=$(k config current-context 2>/dev/null || echo "?")
KSERVER=$(k config view --minify -o jsonpath='{.clusters[0].cluster.server}' 2>/dev/null)
KHOST=$(sed -E 's#https?://([^:/]+).*#\1#' <<<"$KSERVER")
k get --raw /readyz >/dev/null 2>&1 || die "Kubernetes API not reachable at $KSERVER (context $KCTX)"
K8S_VERSION=$(k version -o json 2>/dev/null | jq -r .serverVersion.gitVersion)

NODE_NAMES=(); NODE_IPS=(); NODE_ROLES=(); NOT_READY=()
while IFS=$'\t' read -r n ip role ready os; do
  NODE_NAMES+=("$n"); NODE_IPS+=("$ip"); NODE_ROLES+=("$role")
  [[ $ready == True ]] || NOT_READY+=("$n")
  [[ $os == Talos* ]] || warn "$n reports OS '$os' - not Talos?"
done < <(k get nodes -o json | jq -r '.items[] | [
    .metadata.name,
    ([.status.addresses[] | select(.type=="InternalIP") | .address][0]),
    (if .metadata.labels["node-role.kubernetes.io/control-plane"] != null then "controlplane" else "worker" end),
    ([.status.conditions[] | select(.type=="Ready") | .status][0]),
    .status.nodeInfo.osImage ] | @tsv')

CPS=(); WORKERS=()
for i in "${!NODE_NAMES[@]}"; do
  [[ ${NODE_ROLES[$i]} == controlplane ]] && CPS+=("${NODE_NAMES[$i]}") || WORKERS+=("${NODE_NAMES[$i]}")
done
ip_of()   { local i; for i in "${!NODE_NAMES[@]}"; do [[ ${NODE_NAMES[$i]} == "$1" ]] && { echo "${NODE_IPS[$i]}"; return; }; done; }
role_of() { local i; for i in "${!NODE_NAMES[@]}"; do [[ ${NODE_NAMES[$i]} == "$1" ]] && { echo "${NODE_ROLES[$i]}"; return; }; done; }
CP1_IP=$(ip_of "${CPS[0]}")

TALOS_VERSION=$(t -n "$CP1_IP" version --short 2>/dev/null | awk '/Tag:/{v=$2} END{print v}')
[[ -n $TALOS_VERSION ]] || die "talosctl cannot reach control plane ${CPS[0]} ($CP1_IP) - check TALOSCONFIG / --talos-context"
TALOS_CTX=$(t config info -o json 2>/dev/null | jq -r '.context // "?"')
unreach=()
for i in "${!NODE_NAMES[@]}"; do
  t -n "${NODE_IPS[$i]}" version --short >/dev/null 2>&1 || unreach+=("${NODE_NAMES[$i]}")
done
ETCD_MEMBERS=$(t -n "$CP1_IP" etcd members 2>/dev/null | tail -n +2 | grep -c . || true)
METRICS=0; k get --raw /apis/metrics.k8s.io/v1beta1/nodes >/dev/null 2>&1 && METRICS=1

log "Kubernetes context : $KCTX  ($KSERVER, $K8S_VERSION)"
log "Talos context      : $TALOS_CTX  (Talos $TALOS_VERSION)"
log "Control planes     : ${#CPS[@]}  (${CPS[*]})"
log "Workers            : ${#WORKERS[@]}  (${WORKERS[*]:-none})"
log "etcd members       : $ETCD_MEMBERS"
log "metrics-server     : $([[ $METRICS == 1 ]] && echo yes || echo no)"
log "Tests              : ${TESTS[*]}"
[[ ${#NOT_READY[@]} -eq 0 ]] || die "nodes not Ready: ${NOT_READY[*]} - fix before stress testing"
[[ ${#unreach[@]} -eq 0 ]] || die "Talos API unreachable on: ${unreach[*]}"
[[ $ETCD_MEMBERS -eq ${#CPS[@]} ]] || warn "etcd has $ETCD_MEMBERS members but ${#CPS[@]} control planes"

if wants_chaos && [[ $YES != 1 ]]; then
  printf '\n%sChaos tests will reboot / power off nodes in cluster "%s".%s\n' "$C_R" "$KCTX" "$C_0"
  read -r -p "Type the Kubernetes context name to continue: " answer
  [[ $answer == "$KCTX" ]] || die "aborted"
fi

START_TS=$(utc)
WORK=$(mktemp -d); mkdir -p "$REPORT_DIR"
REPORT="$REPORT_DIR/talos-stress-$(date +%Y%m%d-%H%M%S).md"

# ── Cleanup (always runs) ─────────────────────────────────────────────────────
CORDONED=(); POWERED_OFF=""; API_PROBE_PID=""
cleanup() {
  [[ -n $API_PROBE_PID ]] && kill "$API_PROBE_PID" 2>/dev/null
  if [[ -n $POWERED_OFF ]]; then warn "powering $POWERED_OFF back on"; power on "$POWERED_OFF"; fi
  local n; for n in "${CORDONED[@]}"; do k uncordon "$n" >/dev/null 2>&1; done
  if [[ $KEEP == 1 ]]; then log "keeping namespace $NS (--keep)"
  else k delete namespace "$NS" --wait=false >/dev/null 2>&1; fi
  rm -rf "$WORK"
}
trap cleanup EXIT
trap 'echo; warn "interrupted"; exit 130' INT TERM

# ── Building blocks ───────────────────────────────────────────────────────────
POD_SEC='securityContext: {runAsNonRoot: true, runAsUser: 65534, runAsGroup: 65534, seccompProfile: {type: RuntimeDefault}}'
CTR_SEC='securityContext: {allowPrivilegeEscalation: false, capabilities: {drop: [ALL]}}'

setup_namespace() {
  local i
  for i in $(seq 1 120); do   # a previous run's namespace may still be terminating
    [[ $(k get namespace "$NS" -o jsonpath='{.status.phase}' 2>/dev/null) == Terminating ]] || break
    (( i == 1 )) && log "waiting for previous namespace $NS to finish terminating"
    sleep 2
  done
  k create namespace "$NS" --dry-run=client -o yaml | k apply -f - >/dev/null
  k label namespace "$NS" --overwrite \
    pod-security.kubernetes.io/enforce=restricted app.kubernetes.io/part-of=talos-stress >/dev/null
}

# Canary: a spread-out web Deployment + PDB + Service, and a probe pod that hits the
# Service every 0.5s. Its log is the "can users still reach the app?" signal.
CANARY_READY=0
setup_canary() {
  [[ $CANARY_READY == 1 ]] && return
  local reps=$(( ${#WORKERS[@]} > 1 ? ${#WORKERS[@]} : 2 ))
  k apply -n "$NS" -f - >/dev/null <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: canary-web}
spec:
  replicas: $reps
  selector: {matchLabels: {app: canary-web}}
  template:
    metadata: {labels: {app: canary-web}}
    spec:
      $POD_SEC
      topologySpreadConstraints:
        - {maxSkew: 1, topologyKey: kubernetes.io/hostname, whenUnsatisfiable: DoNotSchedule, labelSelector: {matchLabels: {app: canary-web}}}
      containers:
        - name: web
          image: $IMG_WEB
          ports: [{containerPort: 8080}]
          readinessProbe: {httpGet: {path: /, port: 8080}, periodSeconds: 2}
          resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 64Mi}}
          $CTR_SEC
---
apiVersion: policy/v1
kind: PodDisruptionBudget
metadata: {name: canary-web}
spec:
  minAvailable: 1
  selector: {matchLabels: {app: canary-web}}
---
apiVersion: v1
kind: Service
metadata: {name: canary-web}
spec:
  selector: {app: canary-web}
  ports: [{port: 8080, targetPort: 8080}]
---
apiVersion: apps/v1
kind: Deployment
metadata: {name: canary-probe}
spec:
  replicas: 1
  selector: {matchLabels: {app: canary-probe}}
  template:
    metadata: {labels: {app: canary-probe}}
    spec:
      $POD_SEC
      containers:
        - name: probe
          image: $IMG_CURL
          command: [sh, -c, 'while true; do if curl -fs -o /dev/null -m 1 http://canary-web:8080/; then echo ok; else echo fail; fi; sleep 0.5; done']
          resources: {requests: {cpu: 10m, memory: 16Mi}, limits: {memory: 32Mi}}
          $CTR_SEC
EOF
  k rollout status -n "$NS" deploy/canary-web --timeout=300s >/dev/null &&
  k rollout status -n "$NS" deploy/canary-probe --timeout=300s >/dev/null ||
    die "canary workloads failed to start (image pulls? PSA?) - see: kubectl -n $NS get pods"
  CANARY_READY=1
}
probe_node() { k get pods -n "$NS" -l app=canary-probe -o jsonpath='{.items[0].spec.nodeName}'; }

# canary_stats <since-utc> -> "availability_pct longest_outage_s samples"
canary_stats() {
  k logs -n "$NS" deploy/canary-probe --timestamps --since-time="$1" 2>/dev/null |
    jq -R -s -r '
      [split("\n")[] | select(length > 0) | split(" ")
        | {t: (.[0] | sub("\\.[0-9]+"; "") | fromdateiso8601), ok: (.[1] == "ok")}]
      | if length == 0 then "n/a n/a 0" else
        (map(select(.ok)) | length) as $ok
        | (reduce .[] as $x ({cur: null, max: 0};
             if $x.ok then .cur = null
             else (if .cur == null then .cur = $x.t else . end) | .max = ([.max, ($x.t - .cur + 1)] | max) end)
           | .max) as $outage
        | "\(($ok * 10000 / length | floor) / 100) \($outage) \(length)" end'
}

# API probe from this machine against the configured API endpoint (VIP / LB / CP).
api_probe_start() {
  : > "$WORK/api.log"
  ( while true; do
      if kubectl "${KUBE_ARGS[@]}" get --raw /readyz --request-timeout=2s >/dev/null 2>&1
      then echo "$(now_ms) ok"; else echo "$(now_ms) fail"; fi >> "$WORK/api.log"
      sleep 0.5
    done ) &
  API_PROBE_PID=$!
}
# api_probe_stop -> "availability_pct longest_outage_s"
api_probe_stop() {
  kill "$API_PROBE_PID" 2>/dev/null; wait "$API_PROBE_PID" 2>/dev/null; API_PROBE_PID=""
  awk '{n++} $2=="ok"{ok++; if(start){d=$1-start; if(d>max)max=d}; start=0}
       $2=="fail"{if(!start)start=$1; last=$1}
       END{if(start){d=last-start+500; if(d>max)max=d}
           if(!n){print "n/a n/a"; exit}
           printf "%.2f %.1f\n", ok*100/n, max/1000}' "$WORK/api.log"
}

boot_id()    { k get node "$1" -o jsonpath='{.status.nodeInfo.bootID}' 2>/dev/null; }
node_ready() { k get node "$1" -o jsonpath='{.status.conditions[?(@.type=="Ready")].status}' 2>/dev/null; }

cluster_healthy() { # all nodes Ready + etcd membership intact + Talos health check
  local bad; bad=$(k get nodes --no-headers 2>/dev/null | awk '$2 !~ /^Ready/' | wc -l | tr -d ' ')
  [[ $bad == 0 ]] || return 1
  [[ $(t -n "$CP1_IP" etcd members 2>/dev/null | tail -n +2 | grep -c .) -eq ${#CPS[@]} ]] || return 1
  t -n "$CP1_IP" health --wait-timeout 5m >/dev/null 2>&1
}

vmid_of() { tr ',' '\n' <<<"$VMID_MAP" | awk -F= -v n="$1" '$1==n{print $2}'; }
power() { # power <off|on> <node>
  local cmd; [[ $1 == off ]] && cmd=$POWER_OFF_CMD || cmd=$POWER_ON_CMD
  cmd=${cmd//\{name\}/$2}; cmd=${cmd//\{ip\}/$(ip_of "$2")}; cmd=${cmd//\{vmid\}/$(vmid_of "$2")}
  log "power $1: $cmd"
  bash -c "$cmd" </dev/null
}

# Which control plane currently answers on the API endpoint host (VIP holder)?
vip_holder() {
  local cp
  for cp in "${CPS[@]}"; do
    [[ $(ip_of "$cp") == "$KHOST" ]] && { echo "$cp"; return; }
    t -n "$(ip_of "$cp")" get addresses -o json 2>/dev/null |
      jq -e --arg h "$KHOST" 'select(.spec.address | startswith($h + "/"))' >/dev/null && { echo "$cp"; return; }
  done
}

# ── Tests ─────────────────────────────────────────────────────────────────────
test_api() {
  hdr "api: $API_OBJECTS ConfigMaps x$API_PARALLEL parallel"
  local lat=() i t0 t1 errs
  for i in $(seq 1 30); do
    t0=$(now_ms); k get --raw /readyz >/dev/null 2>&1; lat+=($(( $(now_ms) - t0 )))
  done
  local p50 p95; read -r p50 p95 < <(printf '%s\n' "${lat[@]}" | sort -n |
    awk '{a[NR]=$1} END{print a[int(NR*0.5)], a[int(NR*0.95)]}')

  t0=$(now_ms)
  errs=$(seq 1 "$API_OBJECTS" | xargs -P "$API_PARALLEL" -I{} \
    kubectl "${KUBE_ARGS[@]}" create configmap "stress-{}" -n "$NS" --from-literal=k=v 2>&1 >/dev/null | grep -c . )
  t1=$(now_ms)
  local created; created=$(k get configmap -n "$NS" --no-headers 2>/dev/null | grep -c '^stress-')
  local list_t0; list_t0=$(now_ms); k get configmap -n "$NS" -o json >/dev/null; local list_ms=$(( $(now_ms) - list_t0 ))
  k get configmap -n "$NS" -o name | grep '/stress-' | xargs -P "$API_PARALLEL" -n 20 kubectl "${KUBE_ARGS[@]}" delete -n "$NS" >/dev/null 2>&1
  local rate; rate=$(awk -v n="$created" -v ms="$(( t1 - t0 ))" 'BEGIN{printf "%.1f", n*1000/ms}')

  detail "### api" "- kubectl round-trip to /readyz: p50 ${p50}ms, p95 ${p95}ms (includes kubectl start-up)" \
    "- created $created/$API_OBJECTS ConfigMaps in $(secs $(( t1 - t0 )))s (${rate}/s, $API_PARALLEL parallel clients), errors: $errs" \
    "- list of $created objects: ${list_ms}ms"
  if [[ $created -eq $API_OBJECTS && $errs -eq 0 ]]; then
    record api PASS "${rate} creates/s, readyz p95 ${p95}ms"
  else record api FAIL "$created/$API_OBJECTS created, $errs errors"; fi
}

test_schedule() {
  local nodes=$(( ${#WORKERS[@]} > 0 ? ${#WORKERS[@]} : ${#CPS[@]} ))
  local reps=$(( REPLICAS_PER_WORKER * nodes ))
  hdr "schedule: $reps pause pods across $nodes node(s)"
  k apply -n "$NS" -f - >/dev/null <<EOF
apiVersion: apps/v1
kind: Deployment
metadata: {name: pause}
spec:
  replicas: 0
  selector: {matchLabels: {app: pause}}
  template:
    metadata: {labels: {app: pause}}
    spec:
      $POD_SEC
      terminationGracePeriodSeconds: 1
      containers:
        - name: pause
          image: $IMG_PAUSE
          resources: {requests: {cpu: 5m, memory: 8Mi}, limits: {memory: 16Mi}}
          $CTR_SEC
EOF
  local t0 up down; t0=$(now_ms)
  k scale -n "$NS" deploy/pause --replicas="$reps" >/dev/null
  if k rollout status -n "$NS" deploy/pause --timeout=600s >/dev/null 2>&1; then up=$(( $(now_ms) - t0 ))
  else up=timeout; fi
  local spread; spread=$(k get pods -n "$NS" -l app=pause -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' |
    sort | uniq -c | awk '{printf "%s=%s ", $2, $1}')
  t0=$(now_ms); k scale -n "$NS" deploy/pause --replicas=0 >/dev/null
  while [[ $(k get pods -n "$NS" -l app=pause --no-headers 2>/dev/null | grep -c .) -gt 0 ]]; do
    (( $(now_ms) - t0 > 300000 )) && break; sleep 1; done
  down=$(( $(now_ms) - t0 ))

  if [[ $up == timeout ]]; then
    record schedule FAIL "$reps pods not all Running within 600s"
    detail "### schedule" "- $reps pods did NOT become ready in 600s. Pending reasons:" \
      "\`\`\`" "$(k get events -n "$NS" --field-selector reason=FailedScheduling -o custom-columns=MSG:.message --no-headers | sort | uniq -c | head -5)" "\`\`\`"
  else
    local rate; rate=$(awk -v n="$reps" -v ms="$up" 'BEGIN{printf "%.1f", n*1000/ms}')
    record schedule PASS "$reps pods Running in $(secs "$up")s (${rate} pods/s), gone in $(secs "$down")s"
    detail "### schedule" "- $reps pods to Running: $(secs "$up")s (${rate} pods/s)" "- spread: $spread" "- scale to 0: $(secs "$down")s"
  fi
}

test_churn() {
  hdr "churn: $CHURN_ROUNDS rolling restarts"
  local nodes=$(( ${#WORKERS[@]} > 0 ? ${#WORKERS[@]} : ${#CPS[@]} ))
  local reps=$(( (REPLICAS_PER_WORKER * nodes + 1) / 2 ))
  k get deploy pause -n "$NS" >/dev/null 2>&1 || { REPLICAS_PER_WORKER=$REPLICAS_PER_WORKER test_schedule >/dev/null; }
  k scale -n "$NS" deploy/pause --replicas="$reps" >/dev/null
  k rollout status -n "$NS" deploy/pause --timeout=300s >/dev/null 2>&1
  local i t0 times=() fails=0
  for i in $(seq 1 "$CHURN_ROUNDS"); do
    t0=$(now_ms); k rollout restart -n "$NS" deploy/pause >/dev/null
    if k rollout status -n "$NS" deploy/pause --timeout=300s >/dev/null 2>&1; then times+=("$(secs $(( $(now_ms) - t0 )))s")
    else times+=("timeout"); fails=$((fails+1)); fi
  done
  # Old pods still Terminating are fine; count live pods that aren't Running
  local stuck; stuck=$(k get pods -n "$NS" -l app=pause -o json |
    jq '[.items[] | select(.metadata.deletionTimestamp == null and .status.phase != "Running")] | length')
  k scale -n "$NS" deploy/pause --replicas=0 >/dev/null
  detail "### churn" "- $CHURN_ROUNDS restarts of $reps pods: ${times[*]}" "- pods not Running afterwards: $stuck"
  if [[ $fails -eq 0 && $stuck -eq 0 ]]; then record churn PASS "restarts: ${times[*]}"
  else record churn FAIL "$fails timed out, $stuck stuck pods"; fi
}

test_network() {
  hdr "network: DNS, Service, pod-to-pod on every node"
  setup_canary
  local probe; probe=$(k get pods -n "$NS" -l app=canary-probe -o jsonpath='{.items[0].metadata.name}')
  local svc_ok=0 i out total_t=0
  for i in $(seq 1 20); do
    out=$(k exec -n "$NS" "$probe" -- curl -s -o /dev/null -m 2 -w '%{http_code} %{time_total}' \
      "http://canary-web.$NS.svc.cluster.local:8080/" 2>/dev/null)
    [[ ${out%% *} == 200 ]] && { svc_ok=$((svc_ok+1)); total_t=$(awk -v a="$total_t" -v b="${out##* }" 'BEGIN{print a+b}'); }
  done
  local avg_ms; avg_ms=$(awk -v t="$total_t" -v n="$svc_ok" 'BEGIN{printf "%.1f", n ? t*1000/n : 0}')

  # A one-off pod on every node, curled from the probe: proves each node's pod network
  local n nodes_ok=0 nodes_bad=()
  for n in "${NODE_NAMES[@]}"; do
    k run "net-$n" -n "$NS" --image="$IMG_WEB" --restart=Never --labels=app=net-check \
      --overrides="{\"spec\":{\"nodeName\":\"$n\",\"tolerations\":[{\"operator\":\"Exists\"}],
        \"securityContext\":{\"runAsNonRoot\":true,\"runAsUser\":65534,\"seccompProfile\":{\"type\":\"RuntimeDefault\"}},
        \"containers\":[{\"name\":\"web\",\"image\":\"$IMG_WEB\",\"securityContext\":{\"allowPrivilegeEscalation\":false,\"capabilities\":{\"drop\":[\"ALL\"]}}}]}}" \
      >/dev/null 2>&1
  done
  k wait -n "$NS" --for=condition=Ready pod -l app=net-check --timeout=180s >/dev/null 2>&1
  for n in "${NODE_NAMES[@]}"; do
    local ip; ip=$(k get pod "net-$n" -n "$NS" -o jsonpath='{.status.podIP}' 2>/dev/null)
    if [[ -n $ip ]] && k exec -n "$NS" "$probe" -- curl -fs -o /dev/null -m 3 "http://$ip:8080/" 2>/dev/null
    then nodes_ok=$((nodes_ok+1)); else nodes_bad+=("$n"); fi
  done
  k delete pod -n "$NS" -l app=net-check --wait=false >/dev/null 2>&1
  local egress=no
  k exec -n "$NS" "$probe" -- curl -fs -o /dev/null -m 5 https://registry.k8s.io/ 2>/dev/null && egress=yes

  detail "### network" "- Service via cluster DNS: $svc_ok/20 OK, avg ${avg_ms}ms" \
    "- pod-to-pod reachability: $nodes_ok/${#NODE_NAMES[@]} nodes ${nodes_bad[*]:+(failed: ${nodes_bad[*]})}" \
    "- internet egress from pods: $egress (informational)"
  if [[ $svc_ok -eq 20 && ${#nodes_bad[@]} -eq 0 ]]; then
    record network PASS "Service 20/20 (avg ${avg_ms}ms), pod network OK on all ${#NODE_NAMES[@]} nodes"
  else record network FAIL "Service $svc_ok/20, unreachable nodes: ${nodes_bad[*]:-none}"; fi
}

test_resources() {
  [[ ${#WORKERS[@]} -gt 0 ]] || { record resources SKIP "no worker nodes"; return; }
  hdr "resources: ${STRESS_CPU_PCT}% CPU + ${STRESS_MEM_PCT}% memory on every worker for ${STRESS_DURATION}s"
  setup_canary
  local n
  for n in "${WORKERS[@]}"; do
    local cpu mem cores vm_mb
    read -r cpu mem < <(k get node "$n" -o json | jq -r '.status.allocatable | "\(.cpu) \(.memory)"')
    [[ $cpu == *m ]] && cores=$(( ${cpu%m} / 1000 )) || cores=$cpu
    (( cores < 1 )) && cores=1
    case $mem in *Ki) vm_mb=$(( ${mem%Ki} / 1024 ));; *Mi) vm_mb=${mem%Mi};; *Gi) vm_mb=$(( ${mem%Gi} * 1024 ));; *) vm_mb=$(( mem / 1048576 ));; esac
    vm_mb=$(( vm_mb * STRESS_MEM_PCT / 100 ))
    k apply -n "$NS" -f - >/dev/null <<EOF
apiVersion: v1
kind: Pod
metadata: {name: stress-$n, labels: {app: stress}}
spec:
  nodeName: $n
  restartPolicy: Never
  $POD_SEC
  containers:
    - name: stress
      image: $IMG_STRESS
      args: [--temp-path, /tmp, --cpu, "$cores", --cpu-load, "$STRESS_CPU_PCT", --vm, "1", --vm-bytes, "${vm_mb}M", --vm-keep, --timeout, "${STRESS_DURATION}s", --metrics-brief]
      resources: {requests: {cpu: 10m, memory: 64Mi}, limits: {memory: "$(( vm_mb + 256 ))Mi"}}
      volumeMounts: [{name: tmp, mountPath: /tmp}]
      $CTR_SEC
  volumes: [{name: tmp, emptyDir: {}}]
EOF
    detail "- stress-$n: $cores CPU workers at ${STRESS_CPU_PCT}%, ${vm_mb}MiB memory"
  done
  local since; since=$(utc)
  api_probe_start
  k wait -n "$NS" --for=condition=Ready pod -l app=stress --timeout=180s >/dev/null 2>&1 ||
    warn "not all stress pods started (image pull?)"
  sleep $(( STRESS_DURATION / 2 ))
  local running; running=$(k get pods -n "$NS" -l app=stress --field-selector=status.phase=Running --no-headers 2>/dev/null | grep -c .)
  local top=""; [[ $METRICS == 1 ]] && top=$(k top nodes 2>/dev/null)
  local pressure; pressure=$(k get nodes -o json | jq -r '.items[] | .metadata.name as $n | .status.conditions[]
    | select(.type != "Ready" and .status == "True") | "\($n):\(.type)"' | tr '\n' ' ')
  sleep $(( STRESS_DURATION / 2 + 10 ))
  local api canary; api=$(api_probe_stop); canary=$(canary_stats "$since")
  local evicted; evicted=$(k get pods -A -o json | jq '[.items[] | select(.status.reason == "Evicted")] | length')
  local oom; oom=$(k get pods -n "$NS" -l app=stress -o json | jq '[.items[].status.containerStatuses[]? | select(.state.terminated.reason == "OOMKilled")] | length')
  local notready; notready=$(k get nodes --no-headers | awk '$2 !~ /^Ready/' | grep -c .)
  k delete pod -n "$NS" -l app=stress --wait=false >/dev/null 2>&1

  read -r api_av api_out <<<"$api"; read -r can_av can_out _ <<<"$canary"
  detail "### resources" "- API availability during load: ${api_av}% (longest outage ${api_out}s)" \
    "- canary availability: ${can_av}% (longest outage ${can_out}s)" \
    "- node pressure conditions mid-run: ${pressure:-none}" "- evicted pods (cluster-wide): $evicted, stress OOMKilled: $oom" \
    "- stress pods running mid-test: $running/${#WORKERS[@]}" "- nodes NotReady after: $notready"
  [[ -n $top ]] && detail "\`\`\`" "$top" "\`\`\`"
  if [[ $running -lt ${#WORKERS[@]} ]]; then
    record resources FAIL "only $running/${#WORKERS[@]} stress pods ran - load was not applied (kubectl -n $NS logs -l app=stress)"
  elif [[ $notready -eq 0 && ${api_av%.*} -ge 99 && ${can_av%.*} -ge 99 ]]; then
    record resources PASS "API ${api_av}%, canary ${can_av}%, pressure: ${pressure:-none}, evictions: $evicted"
  else record resources FAIL "API ${api_av}%, canary ${can_av}%, NotReady: $notready, evictions: $evicted"; fi
}

# chaos <test-name> <controlplane|worker> <graceful|crash>
chaos() {
  local name=$1 role=$2 mode=$3 target=""
  if [[ $role == worker ]]; then
    [[ ${#WORKERS[@]} -ge 2 || $FORCE == 1 ]] || { record "$name" SKIP "needs >= 2 workers (or --force)"; return; }
  else
    [[ ${#CPS[@]} -ge 3 || $FORCE == 1 ]] || { record "$name" SKIP "needs >= 3 control planes for quorum (or --force)"; return; }
  fi
  setup_canary
  if [[ -n $TARGET && $(role_of "$TARGET") == "$role" ]]; then target=$TARGET
  elif [[ $role == controlplane ]]; then target=$(vip_holder); target=${target:-${CPS[0]}}
  else # a worker that runs a canary-web pod but not the probe
    local pn; pn=$(probe_node)
    target=$(k get pods -n "$NS" -l app=canary-web -o jsonpath='{range .items[*]}{.spec.nodeName}{"\n"}{end}' | grep -vx "$pn" | head -1)
    target=${target:-${WORKERS[0]}}
  fi
  local ip; ip=$(ip_of "$target")
  local how
  if [[ $mode == graceful ]]; then how="talosctl reboot$([[ $role == worker ]] && echo ' --drain')"
  elif [[ -n $POWER_OFF_CMD ]]; then how="power off ${POWER_HOLD}s"
  else how="talosctl reboot --mode force (no drain)"; fi
  hdr "$name: $target ($ip) via $how"

  cluster_healthy || { record "$name" FAIL "cluster not healthy before test - skipped"; return; }
  local boot0; boot0=$(boot_id "$target")
  local since t0; since=$(utc); api_probe_start; sleep 5; t0=$(now_ms)

  if [[ $mode == graceful ]]; then
    if [[ $role == worker ]]; then
      CORDONED+=("$target")
      t -n "$ip" reboot --drain --wait=false >/dev/null 2>&1 || warn "reboot command returned non-zero"
    else
      t -n "$ip" reboot --wait=false >/dev/null 2>&1 || warn "reboot command returned non-zero"
    fi
  elif [[ -n $POWER_OFF_CMD ]]; then
    POWERED_OFF=$target; power off "$target"
  else
    t -n "$ip" reboot --mode force --wait=false >/dev/null 2>&1 || warn "reboot command returned non-zero"
  fi

  # Track the node until it has a NEW boot ID and is Ready again. A fast reboot can
  # finish inside the node-monitor grace period, so NotReady alone isn't reliable.
  local notready="" back="" stranded="" now_t
  while true; do
    now_t=$(( $(now_ms) - t0 ))
    local st bid; st=$(node_ready "$target"); bid=$(boot_id "$target")
    [[ -z $notready && -n $st && $st != True ]] && notready=$now_t
    if [[ -n $POWERED_OFF ]] && (( now_t >= POWER_HOLD * 1000 )); then
      # How Kubernetes treats pods on a dead node: still bound until the 300s toleration expires
      stranded=$(k get pods -A --field-selector "spec.nodeName=$target" --no-headers 2>/dev/null | grep -c .)
      power on "$target"; POWERED_OFF=""
    fi
    if [[ -z $POWERED_OFF && $st == True && -n $bid && $bid != "$boot0" ]]; then back=$now_t; break; fi
    (( now_t > NODE_TIMEOUT * 1000 )) && break
    sleep 1
  done
  [[ $role == worker && $mode == graceful ]] && k uncordon "$target" >/dev/null 2>&1

  local recovered=no t_rec; t_rec=$(now_ms)
  cluster_healthy && recovered=yes
  local api canary; sleep 5; api=$(api_probe_stop); canary=$(canary_stats "$since")
  read -r api_av api_out <<<"$api"; read -r can_av can_out _ <<<"$canary"
  local nr_txt="not observed (rebooted within the node grace period)"; [[ -n $notready ]] && nr_txt="$(secs "$notready")s"
  local rd_txt="timeout"; [[ -n $back ]] && rd_txt="$(secs "$back")s"

  detail "### $name" "- target: $target ($role, $ip), method: $how" \
    "- node marked NotReady after: $nr_txt; rebooted (new boot ID) and Ready after: $rd_txt" \
    "- API ($KSERVER) availability: ${api_av}%, longest outage ${api_out}s" \
    "- canary app availability: ${can_av}%, longest outage ${can_out}s" \
    "- cluster healthy afterwards (nodes, etcd, talosctl health): $recovered (+$(secs $(( $(now_ms) - t_rec )))s)"
  [[ -n $stranded ]] && detail "- pods still bound to $target after ${POWER_HOLD}s powered off: $stranded (default not-ready toleration is 300s)"

  local status=PASS
  [[ $recovered == no || -z $back ]] && status=FAIL
  # Expectations: planned maintenance should be invisible to the app; crashes are informational
  if [[ $status == PASS && $mode == graceful && $role == worker && ${can_av%.*} -lt 99 ]]; then status=WARN; fi
  record "$name" "$status" "$target: API out ${api_out}s, app ${can_av}% (out ${can_out}s), back in $rd_txt"
}

# ── Run ───────────────────────────────────────────────────────────────────────
setup_namespace
for test in "${TESTS[@]}"; do
  case $test in
    api) test_api ;; schedule) test_schedule ;; churn) test_churn ;;
    network) test_network ;; resources) test_resources ;;
    worker-reboot) chaos worker-reboot worker graceful ;;
    worker-crash)  chaos worker-crash  worker crash ;;
    cp-reboot)     chaos cp-reboot controlplane graceful ;;
    cp-crash)      chaos cp-crash  controlplane crash ;;
  esac
done

# ── Report ────────────────────────────────────────────────────────────────────
{
  echo "# Talos stress report - $KCTX"
  echo
  echo "| | |"; echo "|---|---|"
  echo "| Started | $START_TS |"; echo "| Finished | $(utc) |"
  echo "| Kubernetes | $K8S_VERSION at \`$KSERVER\` |"; echo "| Talos | $TALOS_VERSION (context \`$TALOS_CTX\`) |"
  echo "| Nodes | ${#CPS[@]} control plane (${CPS[*]}), ${#WORKERS[@]} worker (${WORKERS[*]:-}) |"
  echo "| Tool | talos-stress.sh $VERSION |"
  echo; echo "## Results"; echo
  echo "| Test | Result | Summary |"; echo "|---|---|---|"
  for r in "${RESULTS[@]}"; do IFS='|' read -r a b c <<<"$r"; echo "| $a | **$b** | $c |"; done
  echo; echo "## Details"; echo
  printf '%s\n' "${DETAILS[@]}"
} > "$REPORT"

hdr "Summary"
fails=0
for r in "${RESULTS[@]}"; do IFS='|' read -r a b c <<<"$r"; [[ $b == FAIL ]] && fails=$((fails+1)); printf '  %-14s %-4s %s\n' "$a" "$b" "$c"; done
log "report: $REPORT"
exit $(( fails > 0 ? 1 : 0 ))
