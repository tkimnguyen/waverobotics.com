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
problems=()

for stamp in update-success-stamp unattended-upgrades-stamp; do
  f="$DIR/$stamp"
  if [ ! -f "$f" ]; then
    problems+=("$f is missing")
    continue
  fi
  age_h=$(( ($(date +%s) - $(stat -c %Y "$f")) / 3600 ))
  if [ "$age_h" -ge "$MAX_AGE_HOURS" ]; then
    problems+=("$stamp is $age_h hours old (limit $MAX_AGE_HOURS)")
  else
    echo "apt-updates-check: $stamp is $age_h hours old"
  fi
done

if [ "${#problems[@]}" -eq 0 ]; then
  exit 0
fi

# Context first, the problem last: the failure email shows only the last
# 40 log lines.
LC_ALL=C systemctl list-timers --all --no-pager apt-daily.timer apt-daily-upgrade.timer || true
LC_ALL=C systemctl status --no-pager --lines=0 apt-daily.service apt-daily-upgrade.service || true
for p in "${problems[@]}"; do
  echo "apt-updates-check: PROBLEM: $p"
done
exit 1
