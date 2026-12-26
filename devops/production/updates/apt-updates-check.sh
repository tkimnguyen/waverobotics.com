#!/bin/bash
# Fail when the daily apt jobs have not completed recently, so that
# apt-updates-check.service fails and notify-failure@ emails the admin.
# Catches jobs that hang or stop running, which their own failure alerts
# can't see.
#   update-success-stamp: last successful package-list download (apt-daily)
#   unattended-upgrades-stamp: last completed unattended-upgrades run
#     (apt-daily-upgrade), whether or not it installed anything
set -euo pipefail

MAX_AGE_HOURS=${1:-72}
DIR=/var/lib/apt/periodic
fail=0

for stamp in update-success-stamp unattended-upgrades-stamp; do
  f="$DIR/$stamp"
  if [ ! -f "$f" ]; then
    echo "apt-updates-check: $f is missing"
    fail=1
    continue
  fi
  age_h=$(( ($(date +%s) - $(stat -c %Y "$f")) / 3600 ))
  if [ "$age_h" -ge "$MAX_AGE_HOURS" ]; then
    echo "apt-updates-check: $stamp is $age_h hours old (limit $MAX_AGE_HOURS)"
    fail=1
  else
    echo "apt-updates-check: $stamp is $age_h hours old"
  fi
done

if [ "$fail" -ne 0 ]; then
  systemctl list-timers --all --no-pager apt-daily.timer apt-daily-upgrade.timer || true
  systemctl status --no-pager apt-daily.service apt-daily-upgrade.service || true
fi
exit "$fail"
