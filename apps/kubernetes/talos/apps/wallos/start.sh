#!/bin/sh
# Replaces the image's startup.sh, which needs root (usermod, chown -R, crontab, crond). The pod
# runs as the image's own www-data (uid 82) with every capability dropped; the volumes are made
# writable for it by fsGroup. What startup.sh did, minus what root was for:
set -eu

php /var/www/html/endpoints/cronjobs/createdatabase.php
php /var/www/html/endpoints/db/migrate.php
mkdir -p /var/www/html/images/uploads/logos/avatars

# nginx's own folders (emptyDir over /var/lib/nginx hides the image's)
mkdir -p /var/lib/nginx/tmp/client_body /var/lib/nginx/tmp/proxy /var/lib/nginx/tmp/fastcgi \
  /var/lib/nginx/tmp/uwsgi /var/lib/nginx/tmp/scgi /var/lib/nginx/logs

php-fpm -F &
fpm=$!
nginx -g 'daemon off; error_log /dev/stderr warn;' &
web=$!
sh /scripts/scheduler.sh &
sched=$!

# One of the three dying takes the pod down, so Kubernetes restarts it
while kill -0 "$fpm" 2>/dev/null && kill -0 "$web" 2>/dev/null && kill -0 "$sched" 2>/dev/null; do
  sleep 5
done
echo "a process exited: stopping the pod" >&2
exit 1
