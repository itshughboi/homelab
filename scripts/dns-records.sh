#!/usr/bin/env bash
# The static DNS records of hughboi.cc as a file in git: network/dns/hughboi.cc.tsv.
# BIND's zones are dynamic (ExternalDNS updates them too), so a record is changed with a signed
# update (nsupdate + the TSIG key), never by editing a zone file: BIND ignores an edited file,
# which is how pbs.hughboi.cc kept its old address on 2026-11-30.
#
#   scripts/dns-records.sh            show how the file differs from the live zone (reads only)
#   scripts/dns-records.sh --apply    the same, then send the differences as one signed update
#   scripts/dns-records.sh export     overwrite the file with the live records (notes are kept)
#   scripts/dns-records.sh check      the look without the key: asks the server for each record
#                                     in the file, one by one. Sees a changed or missing record,
#                                     not an extra one. For the hourly drift check, which does
#                                     not run as root (scripts/config-drift.sh).
#
# Handles A, CNAME and MX records. Never touches SOA, NS, or anything under talos.hughboi.cc
# (ExternalDNS owns that). The file is the whole truth for what it handles: a live record of
# those types that is not in the file is removed by --apply (the diff shows it first).
# Runs ON ATHENA, where the key is (config/named.conf.key of the bind9 service; root reads it):
# normally through the playbook ansible/playbooks/docker/dns-records (Semaphore template
# dns-records). Exit 1 when the file and the zone differ and nothing was applied.
# Needs dig and nsupdate. DNS_SERVER, DNS_ZONE and DNS_TSIG_KEY override the defaults.
set -uo pipefail
cd "$(dirname "$0")/.." || exit 1
ZONE=${DNS_ZONE:-hughboi.cc}; SERVER=${DNS_SERVER:-10.10.10.8}
KEY=${DNS_TSIG_KEY:-/home/hughboi/bind9/config/named.conf.key}
FILE=network/dns/$ZONE.tsv
cmd=${1:-}
[[ -z $cmd || $cmd == --apply || $cmd == export || $cmd == check ]] || { sed -n '2,22p' "$0" | sed 's/^# \{0,1\}//'; exit 2; }
D=$(mktemp -d); trap 'rm -rf "$D"' EXIT
T=$'\t'
if [[ $cmd == check ]]; then
  [[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
  dig +norecurse +time=3 +tries=2 "@$SERVER" "$ZONE" SOA +short | grep -q . || { echo "no answer from $SERVER for $ZONE"; exit 3; }
  grep -vE '^[[:space:]]*(#|$)' "$FILE" | awk -F'\t' '{print $1 "\t" $2 "\t" $3 "\t" $4}' | sort -u > "$D/file"
  awk -F'\t' '{print $1 "\t" $3}' "$D/file" | sort -u | while IFS=$T read -r n ty; do
    if [[ $n == @ ]]; then q="$ZONE."; else q="$n.$ZONE."; fi
    dig +norecurse +noall +answer +time=3 +tries=2 "@$SERVER" "$q" "$ty" | awk -v n="$n" -v ty="$ty" '$3 == "IN" && $4 == ty {v = $5; for (i = 6; i <= NF; i++) v = v " " $i; print n "\t" $2 "\t" ty "\t" v}'
  done | sort -u > "$D/live"
  if diff -u --label "live zone $ZONE" --label "git: $FILE" "$D/live" "$D/file" > "$D/diff"; then
    echo "in sync: $(wc -l < "$D/file" | tr -d ' ') records answer as the file says"; exit 0
  fi
  cat "$D/diff"; echo; echo "The live zone differs (lines with + are in git, lines with - are live)."; exit 1
fi
[[ -r $KEY ]] || { echo "cannot read the TSIG key $KEY: run this on Athena as root (the playbook does)"; exit 3; }
# The live zone as lines "name TAB ttl TAB type TAB value", names without the zone.
live() {
  dig "@$SERVER" "$ZONE" AXFR -k "$KEY" +nocomments > "$D/axfr" 2>&1 || { echo "zone transfer failed: $(tail -2 "$D/axfr")"; exit 3; }
  grep -q "IN[[:space:]]*SOA" "$D/axfr" || { echo "zone transfer returned no zone: $(tail -2 "$D/axfr")"; exit 3; }
  awk -v z="$ZONE." '
    $3 == "IN" && ($4 == "A" || $4 == "CNAME" || $4 == "MX") {
      n = $1
      if (n == "talos." z || n ~ ("\\.talos\\." z "$")) next
      if (n == z) n = "@"; else sub("\\." z "$", "", n)
      v = $5; for (i = 6; i <= NF; i++) v = v " " $i
      print n "\t" $2 "\t" $4 "\t" v
    }' "$D/axfr" | sort -u > "$1"
}
live "$D/live"
if [[ $cmd == export ]]; then
  { grep '^#' "$FILE" 2>/dev/null
    while IFS=$T read -r n ttl ty v; do
      note=$(awk -F'\t' -v n="$n" -v ty="$ty" -v v="$v" '$1 == n && $3 == ty && $4 == v {print $5; exit}' "$FILE" 2>/dev/null)
      printf '%s\t%s\t%s\t%s\t%s\n' "$n" "$ttl" "$ty" "$v" "$note"
    done < "$D/live"; } > "$D/new"
  cp "$D/new" "$FILE"; echo "wrote $FILE from the live zone ($(wc -l < "$D/live" | tr -d ' ') records)"; exit 0
fi
[[ -r $FILE ]] || { echo "cannot read $FILE"; exit 2; }
grep -vE '^[[:space:]]*(#|$)' "$FILE" | awk -F'\t' '{print $1 "\t" $2 "\t" $3 "\t" $4}' | sort -u > "$D/file"
# The file must look like the zone before it may remove anything from it.
bad=$(awk -F'\t' 'NF != 4 || $1 == "" || $2 !~ /^[0-9]+$/ || ($3 != "A" && $3 != "CNAME" && $3 != "MX") || $4 == "" {print "  line: " $0}' "$D/file")
[[ -z $bad ]] || { echo "$FILE has lines that are not name, lifetime, type (A, CNAME or MX), value, separated by tabs:"; echo "$bad"; exit 4; }
grep -q "^ns1${T}[0-9]*${T}A${T}" "$D/file" || { echo "$FILE has no A record for ns1: refusing, the zone's own name server would lose its address"; exit 4; }
(( $(wc -l < "$D/file") >= 5 )) || { echo "$FILE has fewer than 5 records: refusing, that does not look like the whole zone"; exit 4; }
if diff -u --label "live zone $ZONE" --label "git: $FILE" "$D/live" "$D/file" > "$D/diff"; then
  echo "in sync: $(wc -l < "$D/file" | tr -d ' ') records match the file"; exit 0
fi
cat "$D/diff"; echo
if [[ $cmd != --apply ]]; then
  echo "The live zone differs (lines with + are in git, lines with - are live). Nothing was changed: run again with --apply."; exit 1
fi
# One update per name+type whose set of records differs: delete the set, add the file's.
fq() { if [[ $1 == @ ]]; then echo "$ZONE."; else echo "$1.$ZONE."; fi; }
{ echo "server $SERVER"; echo "zone $ZONE"
  cat "$D/live" "$D/file" | awk -F'\t' '{print $1 "\t" $3}' | sort -u | while IFS=$T read -r n ty; do
    a=$(awk -F'\t' -v n="$n" -v ty="$ty" '$1 == n && $3 == ty' "$D/live"); b=$(awk -F'\t' -v n="$n" -v ty="$ty" '$1 == n && $3 == ty' "$D/file")
    [[ $a == "$b" ]] && continue
    echo "update delete $(fq "$n") $ty"
    [[ -n $b ]] && while IFS=$T read -r _ ttl _ v; do echo "update add $(fq "$n") $ttl $ty $v"; done <<<"$b"
  done
  echo send; } > "$D/update"
grep '^update' "$D/update" | sed 's/^/  /'
nsupdate -k "$KEY" "$D/update" > "$D/out" 2>&1 || { echo "NOT APPLIED: nsupdate refused the update (nothing was changed: it is one transaction): $(cat "$D/out")"; exit 5; }
live "$D/after"
if diff -u --label "live zone $ZONE" --label "git: $FILE" "$D/after" "$D/file"; then
  echo "done: the live zone now matches $FILE"
else echo "!!! NOT DONE: the update was accepted but the zone still differs (above)"; exit 5; fi
