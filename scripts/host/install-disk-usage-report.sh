#!/usr/bin/env bash
# Install the disk-usage report on this host (dock-prod) as a systemd timer: hourly, as root (du
# needs root for some paths), logging to /var/log/disk-usage.log, which Alloy ships to Loki.
# Removes the cron job earlier versions installed. Safe to run again.
#   scripts/host/install-disk-usage-report.sh        (on the host, from its checkout; uses sudo)
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
DEST=/usr/local/bin/disk-usage-report.sh

sudo install -m 0755 "$SCRIPT_DIR/disk-usage-report.sh" "$DEST"
sudo tee /etc/systemd/system/disk-usage-report.service >/dev/null <<EOF
[Unit]
Description=Log what is using disk space (for Loki)

[Service]
Type=oneshot
ExecStart=$DEST
EOF
sudo tee /etc/systemd/system/disk-usage-report.timer >/dev/null <<EOF
[Unit]
Description=Hourly disk-usage report

[Timer]
OnCalendar=hourly
RandomizedDelaySec=5min
Persistent=true

[Install]
WantedBy=timers.target
EOF
sudo rm -f /etc/cron.d/disk-usage-report
sudo systemctl daemon-reload
sudo systemctl enable --now disk-usage-report.timer
sudo systemctl start disk-usage-report.service
echo "Installed: $DEST + disk-usage-report.timer (hourly); the old cron job is gone"
systemctl list-timers disk-usage-report.timer --no-pager
tail -n 3 /var/log/disk-usage.log
