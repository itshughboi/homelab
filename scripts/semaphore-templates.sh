#!/usr/bin/env bash
# Semaphore's task templates as a file in git: ansible/semaphore/templates.json.
# A template is what Semaphore runs: a name, a playbook, where it may run, the variables it asks
# for. They used to exist only in Semaphore's database.
#
#   scripts/semaphore-templates.sh            compare Semaphore with the file (reads only);
#                                             exit 1 when they differ
#   scripts/semaphore-templates.sh --apply    create the templates that are missing and update the
#                                             ones that differ. Never deletes: a template that is in
#                                             Semaphore but not in the file is only reported.
#   scripts/semaphore-templates.sh export     rewrite the file from Semaphore (after a change made
#                                             in the UI on purpose)
#
# In the file, inventory, repository and variable group are named, not numbered, so the file
# also fits a rebuilt Semaphore where the numbers differ. Those three, the SSH key and schedules
# are not created by this script (one of each today; README next to the file).
# Token: SEMAPHORE_API_TOKEN, or a hidden prompt (user menu -> API Tokens; make one for the
# occasion and delete it afterwards). Needs curl and jq.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE=ansible/semaphore/templates.json
# HTTPS through the edge: the API token never crosses the LAN in plain text.
URL=${SEMAPHORE_URL:-https://semaphore.hughboi.cc}; P=${SEMAPHORE_PROJECT_ID:-1}
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export ]] || { sed -n '2,19p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
[[ $cmd == export || -r $FILE ]] || { echo "cannot read $FILE (first time: scripts/semaphore-templates.sh export)"; exit 2; }
D=$(mktemp -d); trap 'rm -rf "$D"; unset TOK' EXIT
TOK=${SEMAPHORE_API_TOKEN:-}
if [[ -n ${SEMAPHORE_FROM_DIR:-} ]]; then   # tests: compare against saved answers (scripts/semaphore-export.sh), never writes
  [[ $cmd != --apply ]] || { echo "SEMAPHORE_FROM_DIR is for looking only"; exit 2; }
  for f in templates inventory repositories environment; do cp "$SEMAPHORE_FROM_DIR/$f.json" "$D/$f.json"; done
else
  [[ -n $TOK ]] || { printf 'Semaphore API token: ' >&2; read -rs TOK; echo >&2; }
  api() { local a=(-sS --fail-with-body -m 30 -X "$1" -H "Authorization: Bearer $TOK" -H "Content-Type: application/json"); [[ -n ${3:-} ]] && a+=(--data-binary "$3"); curl "${a[@]}" "$URL/api/project/$P$2"; }
  for f in templates inventory repositories environment; do api GET "/$f" > "$D/$f.json" || { echo "could not read /$f from $URL"; exit 3; }; done
fi
# Live templates in the shape of the file: names instead of numbers, only what a person sets.
SHAPE='def nm(a; i): i as $i | ([a[] | select(.id == $i) | .name] | first) // null;
  [.[] | {name, description: (.description // ""), playbook,
    inventory: nm($inv[0]; .inventory_id), repository: nm($repo[0]; .repository_id),
    environment: (if (.environment_id // 0) == 0 then null else nm($env[0]; .environment_id) end),
    arguments: ((.arguments // "[]") | (try fromjson catch [])),
    limit: (.task_params.limit // []), allow_override_limit: (.task_params.allow_override_limit // false),
    survey_vars: [(.survey_vars // [])[] | {name, required: (.required // false), description: (.description // "")}]}]
  | sort_by(.name)'
jq --slurpfile inv "$D/inventory.json" --slurpfile repo "$D/repositories.json" --slurpfile env "$D/environment.json" "$SHAPE" "$D/templates.json" > "$D/live.json"

if [[ $cmd == export ]]; then
  mkdir -p "$(dirname "$FILE")"; cp "$D/live.json" "$FILE"
  echo "wrote $FILE: $(jq length "$FILE") templates"; exit 0
fi
jq -e 'type == "array" and all(.[]; (.name | type == "string") and (.playbook | type == "string"))' "$FILE" >/dev/null || { echo "$FILE is not a list of templates with name and playbook"; exit 4; }
n=0
while IFS= read -r name; do
  want=$(jq -S -c --arg n "$name" '.[] | select(.name == $n) | {name, description: (.description // ""), playbook, inventory, repository, environment: (.environment // null), arguments: (.arguments // []), limit: (.limit // []), allow_override_limit: (.allow_override_limit // false), survey_vars: [(.survey_vars // [])[] | {name, required: (.required // false), description: (.description // "")}]}' "$FILE")
  have=$(jq -S -c --arg n "$name" '.[] | select(.name == $n)' "$D/live.json")
  if [[ -z $have ]]; then echo "create  $name  ($(jq -r .playbook <<<"$want"))"; op=create
  elif [[ $have == "$want" ]]; then echo "ok      $name"; continue
  else
    echo "update  $name: $(jq -c --argjson w "$want" 'with_entries(select(.value != $w[.key]))' <<<"$have")  ->  $(jq -c --argjson h "$have" 'with_entries(select(.value != $h[.key]))' <<<"$want")"; op=update
  fi
  n=$((n + 1))
  [[ $cmd == --apply ]] || continue
  ids=$(jq -c -n --argjson w "$want" --slurpfile inv "$D/inventory.json" --slurpfile repo "$D/repositories.json" --slurpfile env "$D/environment.json" '
    def id(a; n): ([a[] | select(.name == n) | .id] | first) // null;
    {inventory_id: id($inv[0]; $w.inventory), repository_id: id($repo[0]; $w.repository),
     environment_id: (if $w.environment == null then null else id($env[0]; $w.environment) end)}')
  jq -e '.inventory_id != null and .repository_id != null' <<<"$ids" >/dev/null || { echo "   FAILED: Semaphore has no inventory or repository with the name the file gives for $name"; exit 5; }
  if [[ $(jq -r '.environment // ""' <<<"$want") != "" && $(jq -r '.environment_id' <<<"$ids") == null ]]; then echo "   FAILED: Semaphore has no variable group named $(jq -r .environment <<<"$want")"; exit 5; fi
  base=$(jq -c --arg n "$name" '([.[] | select(.name == $n)] | first) // {} | del(.last_task, .tasks, .permissions)' "$D/templates.json")
  body=$(jq -c --argjson w "$want" --argjson ids "$ids" --argjson p "$P" '
    . + {project_id: $p, name: $w.name, description: $w.description, playbook: $w.playbook, app: (.app // "ansible"), type: (.type // ""),
         inventory_id: $ids.inventory_id, repository_id: $ids.repository_id,
         arguments: ($w.arguments | tojson),
         survey_vars: [$w.survey_vars[] | {name, title: .name, description, required, type: ""}],
         task_params: ({allow_override_limit: $w.allow_override_limit} + (if ($w.limit | length) > 0 then {limit: $w.limit} else {} end))}
    | if $ids.environment_id == null then del(.environment_id) + {environment_ids: []} else . + {environment_id: $ids.environment_id, environment_ids: [$ids.environment_id]} end' <<<"$base")
  if [[ $op == create ]]; then api POST /templates "$body" > "$D/out.json" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; exit 5; }
  else api PUT "/templates/$(jq -r .id <<<"$base")" "$body" > "$D/out.json" || { echo "   FAILED: $(head -c 400 "$D/out.json")"; exit 5; }; fi
  echo "   done"
done < <(jq -r '.[].name' "$FILE")
jq -r '.[].name' "$D/live.json" | grep -vxF -f <(jq -r '.[].name' "$FILE") | sed 's/^/extra   /; s/$/: in Semaphore, not in the file (left alone)/' || true
if [[ $cmd == --apply ]]; then echo "$n changed."; exit 0; fi
echo "$n would change. Nothing was changed: run again with --apply."
[[ $n == 0 ]]
