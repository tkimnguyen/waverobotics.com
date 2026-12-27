#!/bin/bash
# Runs on a Mac (launchd agent com.waverobotics.backup-pull): copies the
# server's nightly Plone backups (database backups + latest blob snapshot)
# to this Mac, one dated folder per day, unchanged files hard-linked to the
# previous day's (so a day costs only what changed); keeps 7 days.
# The SSH key can only read /home/plone/backups (see backup-pull-rrsync), so
# paths below are relative to that folder. rrsync refuses --delete, hence the
# fresh folder per day instead of a mirror.
# On any failure, or if the newest database backup is over 30 hours old,
# it shows a macOS notification. Log: ~/Library/Logs/waverobotics-backup-pull.log
set -o pipefail  # no -u: macOS bash 3.2 treats empty arrays as unset

# HOST=plone@<server address>, set in this file (kept out of the repo):
CONF="$HOME/.config/waverobotics-backup-pull.conf"
HOST=
[ -f "$CONF" ] && . "$CONF"
KEY="$HOME/.ssh/waverobotics_backup_pull"
DEST="$HOME/Backups/waverobotics"
MAX_AGE_HOURS=30
SSH="ssh -i $KEY -o IdentitiesOnly=yes -o BatchMode=yes -o ConnectTimeout=30"

notify() {
  osascript -e "display notification \"$1\" with title \"waverobotics backup pull\"" || true
}
fail() {
  echo "$(date '+%F %T') FAILED: $1"
  notify "Failed: $1"
  exit 1
}

echo "$(date '+%F %T') start"
[ -n "$HOST" ] || fail "HOST is not set in $CONF"
TODAY=$(date +%F)
SNAP="$DEST/$TODAY"
mkdir -p "$DEST" && chmod 700 "$DEST" || fail "cannot create $DEST"
rm -rf "$SNAP.partial"
mkdir -p "$SNAP.partial" || fail "cannot create $SNAP.partial"

link_fs=() link_blobs=()
if [ -d "$DEST/latest/" ]; then
  link_fs=(--link-dest="$DEST/latest/filestorage")
  link_blobs=(--link-dest="$DEST/latest/blobs")
fi

/usr/bin/rsync -a ${link_fs[@]+"${link_fs[@]}"} -e "$SSH" "$HOST:filestorage/" "$SNAP.partial/filestorage/" \
  || fail "copy of database backups (filestorage) failed"
/usr/bin/rsync -a ${link_blobs[@]+"${link_blobs[@]}"} -e "$SSH" "$HOST:blobs/latest/" "$SNAP.partial/blobs/" \
  || fail "copy of uploaded files (blobs) failed"

newest=$(ls -t "$SNAP.partial"/filestorage/*.fsz 2>/dev/null | head -1)
[ -n "$newest" ] || fail "no database backup (.fsz) found"
age_h=$(( ($(date +%s) - $(stat -f %m "$newest")) / 3600 ))

# A second run on the same day replaces that day's folder.
rm -rf "$SNAP" && mv "$SNAP.partial" "$SNAP" || fail "cannot move $SNAP.partial into place"
ln -sfn "$TODAY" "$DEST/latest"
# Keep the 7 newest days.
ls -1d "$DEST"/20[0-9][0-9]-[0-9][0-9]-[0-9][0-9] | sort -r | tail -n +8 | while read -r old; do
  rm -rf "$old"
done

if [ "$age_h" -ge "$MAX_AGE_HOURS" ]; then
  fail "newest database backup is $age_h hours old: the server's nightly backup may have stopped"
fi

date '+%F %T' > "$DEST/last-success"
echo "$(date '+%F %T') ok: newest $(basename "$newest") ($age_h h old), $(du -sh "$DEST" | cut -f1) total"
