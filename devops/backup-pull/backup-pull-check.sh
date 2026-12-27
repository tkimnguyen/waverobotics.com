#!/bin/bash
# Fail when no backup pull has connected recently, so that
# backup-pull-check.service fails and notify-failure@ emails the admin.
# backup-pull-rrsync touches the stamp on every pull.
set -euo pipefail

STAMP=/home/plone/.backup-last-pull
MAX_AGE_HOURS=${1:-72}

if [ ! -f "$STAMP" ]; then
  echo "backup-pull-check: PROBLEM: $STAMP is missing: no pull has ever connected"
  exit 1
fi
age_h=$(( ($(date +%s) - $(stat -c %Y "$STAMP")) / 3600 ))
if [ "$age_h" -ge "$MAX_AGE_HOURS" ]; then
  echo "backup-pull-check: PROBLEM: last backup pull was $age_h hours ago (limit $MAX_AGE_HOURS); is the Mac on, and is its address allowed by the firewall?"
  exit 1
fi
echo "backup-pull-check: last backup pull $age_h hours ago"
