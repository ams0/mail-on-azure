#!/usr/bin/env bash
# Restore all Stalwart mail state from a backup.sh archive.
#
#   sudo ./restore.sh /var/backups/stalwart/stalwart-20260625-033000.tar.zst
#   sudo ./restore.sh            # uses the newest archive in BACKUP_DIR
#
# This REPLACES /var/lib/stalwart wholesale (the old tree is moved aside to
# /var/lib/stalwart.bak-<ts>, not deleted). For per-account restores instead,
# see the "stalwart-cli import account" note in docs/DEPLOY.md.
set -euo pipefail

# Pick up BACKUP_DIR from the installed config if present (set by setup.sh).
[ -f /etc/stalwart/backup.env ] && . /etc/stalwart/backup.env
: "${BACKUP_DIR:=/var/backups/stalwart}"
DATA_DIR="/var/lib/stalwart"

log() { echo "[stalwart-restore] $*"; }
[ "$(id -u)" -eq 0 ] || { echo "run as root" >&2; exit 1; }

archive="${1:-}"
if [ -z "$archive" ]; then
  archive="$(ls -1t "$BACKUP_DIR"/stalwart-*.tar.zst 2>/dev/null | head -n1 || true)"
  [ -n "$archive" ] || { echo "no archive given and none found in $BACKUP_DIR" >&2; exit 1; }
  log "no archive specified; using newest: $archive"
fi
test -f "$archive" || { echo "archive not found: $archive" >&2; exit 1; }

read -rp "Replace $DATA_DIR from $archive ? [y/N] " ans
[[ "$ans" =~ ^[Yy]$ ]] || { echo "aborted"; exit 1; }

if systemctl is-active --quiet stalwart; then
  log "stopping stalwart"
  systemctl stop stalwart
fi

if [ -e "$DATA_DIR" ]; then
  bak="$DATA_DIR.bak-$(date +%Y%m%d-%H%M%S)"
  log "moving existing $DATA_DIR -> $bak"
  mv "$DATA_DIR" "$bak"
fi

log "extracting $archive"
mkdir -p "$(dirname "$DATA_DIR")"
zstd -dc "$archive" | tar -C "$(dirname "$DATA_DIR")" -xf -

# The service runs as the stalwart user; make sure it owns its data.
chown -R stalwart:stalwart "$DATA_DIR"

log "starting stalwart"
systemctl start stalwart
log "done — verify with: journalctl -u stalwart -f"
