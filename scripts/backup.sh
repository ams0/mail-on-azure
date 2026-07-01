#!/usr/bin/env bash
# Full, consistent backup of all Stalwart mail state.
#
# Because the homelab build keeps RocksDB metadata AND message blobs under
# /var/lib/stalwart (no Azure Blob), one tarball captures every account. We
# briefly stop stalwart so the RocksDB snapshot is consistent — a few seconds
# of downtime, fine for a lab. Restore with restore.sh.
#
# Config comes from /etc/stalwart/backup.env (rendered by setup.sh):
#   BACKUP_DIR, BACKUP_RETENTION
set -euo pipefail

: "${BACKUP_DIR:=/var/backups/stalwart}"
: "${BACKUP_RETENTION:=14}"
DATA_DIR="/var/lib/stalwart"

log() { echo "[stalwart-backup] $*"; }

command -v zstd >/dev/null 2>&1 || { echo "zstd not installed" >&2; exit 1; }
test -d "$DATA_DIR" || { echo "$DATA_DIR missing" >&2; exit 1; }

mkdir -p "$BACKUP_DIR"
ts="$(date +%Y%m%d-%H%M%S)"
archive="$BACKUP_DIR/stalwart-$ts.tar.zst"
tmp="$archive.partial"

# Stop the service for a consistent snapshot, guaranteeing restart even on error.
was_active=0
if systemctl is-active --quiet stalwart; then
  was_active=1
  log "stopping stalwart for a consistent snapshot"
  systemctl stop stalwart
fi
restart() { if [ "$was_active" -eq 1 ]; then log "restarting stalwart"; systemctl start stalwart; fi; }
trap restart EXIT

log "archiving $DATA_DIR -> $archive"
tar -C "$(dirname "$DATA_DIR")" -cf - "$(basename "$DATA_DIR")" \
  | zstd -q -T0 -19 -o "$tmp"
mv "$tmp" "$archive"
sync

# Restart now so downtime ends before the (potentially slow) prune/verify.
restart
trap - EXIT

size="$(du -h "$archive" | cut -f1)"
log "wrote $archive ($size)"

# Retention: keep the newest $BACKUP_RETENTION archives.
mapfile -t old < <(ls -1t "$BACKUP_DIR"/stalwart-*.tar.zst 2>/dev/null | tail -n +"$((BACKUP_RETENTION + 1))")
for f in "${old[@]:-}"; do
  [ -n "$f" ] || continue
  log "pruning old backup $f"
  rm -f "$f"
done

log "done"
