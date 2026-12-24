#!/bin/sh
# Wallos's scheduled jobs (the image's /etc/wallos/cronjobs) without crond, which needs root. Same
# jobs at the same times in the pod's TZ, with one left out on purpose: checkforupdates.php, which
# asks api.github.com for the newest release every 6 hours. New versions come from Renovate
# (docs/5-security/Telemetry.md).
# `scheduler.sh --tick "MM HH DD W"` runs the jobs due at that minute once and waits for them: the test.
J=/var/www/html/endpoints/cronjobs

run() {   # run <script> [argument]
  timeout 300 php "$J/$1.php" ${2:+"$2"} >> "/var/log/cron/$1.log" 2>&1 &
}

tick() {   # tick MM HH DD W   (W: 1 = Monday)
  min=${1#0}; hour=${2#0}; dom=${3#0}; dow=$4
  : "${min:=0}" "${hour:=0}"
  [ "$min" -eq 0 ] && [ "$hour" -eq 1 ] && run updatenextpayment
  [ "$min" -eq 0 ] && [ "$hour" -eq 2 ] && run updateexchange
  [ "$min" -eq 0 ] && [ "$hour" -eq 8 ] && run sendcancellationnotifications
  [ "$min" -eq 0 ] && [ "$hour" -eq 9 ] && run sendnotifications
  [ $((min % 2)) -eq 0 ] && run sendverificationemails
  [ $((min % 2)) -eq 0 ] && run sendresetpasswordemails
  [ "$min" -eq 30 ] && [ "$hour" -eq 1 ] && [ "$dow" -eq 1 ] && run storetotalyearlycost
  [ "$min" -eq 0 ] && [ "$hour" -eq 3 ] && run cleanupresettokens
  [ "$min" -eq 30 ] && [ "$hour" -eq 3 ] && [ "$dow" -eq 1 ] && run generaterecommendations weekly
  [ "$min" -eq 0 ] && [ "$hour" -eq 4 ] && [ "$dom" -eq 1 ] && run generaterecommendations monthly
  return 0
}

if [ "${1:-}" = "--tick" ]; then
  IFS=' ' read -r m h d w <<EOT
$2
EOT
  tick "$m" "$h" "$d" "$w"
  wait
  exit 0
fi

while :; do
  sleep $((60 - $(date +%S | sed 's/^0//')))
  now=$(date '+%M %H %d %u')   # one reading, so the fields cannot straddle a minute
  IFS=' ' read -r m h d w <<EOT
$now
EOT
  tick "$m" "$h" "$d" "$w"
done
