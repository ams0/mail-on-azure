#!/usr/bin/env bash
# setup.sh — provision Stalwart Mail Server + Caddy/Cypht webmail on a generic
# Ubuntu 24.04 VM (e.g. a Proxmox guest). Idempotent: safe to re-run.
#
# Replaces the old Azure cloud-init: no blobfuse2, no Key Vault, no managed
# identity. Message blobs live on local disk; secrets come from ./config.env.
#
#   cp config.env.example config.env && $EDITOR config.env
#   sudo ./setup.sh
#
# After it finishes, complete Stalwart's first-boot wizard (port 8080 over an
# SSH tunnel). See docs/DEPLOY.md.
set -euo pipefail

REPO_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
log() { echo -e "\n=== $* ==="; }
die() { echo "ERROR: $*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || die "run as root (sudo ./setup.sh)"

# --- Load + validate config -------------------------------------------------
[ -f "$REPO_DIR/config.env" ] || die "config.env not found — copy config.env.example and fill it in"
# shellcheck disable=SC1091
source "$REPO_DIR/config.env"

: "${DOMAIN:?set DOMAIN in config.env}"
: "${MAIL_HOSTNAME:?set MAIL_HOSTNAME in config.env}"
: "${WEBMAIL_HOSTNAME:?set WEBMAIL_HOSTNAME in config.env}"
: "${ADMIN_EMAIL:?set ADMIN_EMAIL in config.env}"
: "${STALWART_ADMIN_PASSWORD:?set STALWART_ADMIN_PASSWORD in config.env}"
: "${CF_API_TOKEN:?set CF_API_TOKEN in config.env}"
: "${BACKUP_DIR:=/var/backups/stalwart}"
: "${BACKUP_RETENTION:=14}"
: "${BACKUP_ONCALENDAR:=*-*-* 03:30:00}"
: "${STALWART_VERSION:=latest}"

# --- Base packages ----------------------------------------------------------
log "Installing base packages"
export DEBIAN_FRONTEND=noninteractive
apt-get update -y
apt-get install -y curl jq ca-certificates gnupg lsb-release tar zstd

# --- Docker engine + compose plugin (official repo) -------------------------
if ! command -v docker >/dev/null 2>&1; then
  log "Installing Docker"
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg -o /etc/apt/keyrings/docker.asc
  chmod a+r /etc/apt/keyrings/docker.asc
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.asc] https://download.docker.com/linux/ubuntu $(. /etc/os-release && echo "$VERSION_CODENAME") stable" \
    > /etc/apt/sources.list.d/docker.list
  apt-get update -y
  apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin
fi
# Let the login user drive docker without sudo (best-effort).
if [ -n "${SUDO_USER:-}" ] && id "$SUDO_USER" >/dev/null 2>&1; then
  usermod -aG docker "$SUDO_USER" || true
fi

# --- Stalwart binary --------------------------------------------------------
log "Installing Stalwart ($STALWART_VERSION)"
id stalwart >/dev/null 2>&1 || useradd --system --no-create-home --shell /usr/sbin/nologin stalwart
mkdir -p /opt/stalwart/bin /etc/stalwart /var/lib/stalwart/data /var/lib/stalwart/blobs

if [ "$STALWART_VERSION" = "latest" ]; then
  url="https://github.com/stalwartlabs/stalwart/releases/latest/download/stalwart-x86_64-unknown-linux-gnu.tar.gz"
else
  url="https://github.com/stalwartlabs/stalwart/releases/download/${STALWART_VERSION}/stalwart-x86_64-unknown-linux-gnu.tar.gz"
fi
curl -fsSL -o /tmp/stalwart.tar.gz "$url"
tar -xzf /tmp/stalwart.tar.gz -C /opt/stalwart/bin
chmod +x /opt/stalwart/bin/stalwart
chown -R stalwart:stalwart /opt/stalwart /var/lib/stalwart /etc/stalwart

# --- Stalwart recovery-admin env -------------------------------------------
# Pins a bootstrap 'admin' login so you can reach the first-boot wizard. Remove
# it after creating the real admin account (see docs/DEPLOY.md).
log "Writing /etc/stalwart/stalwart.env"
umask 027
cat > /etc/stalwart/stalwart.env <<EOF
STALWART_HOSTNAME=${MAIL_HOSTNAME}
STALWART_PUBLIC_URL=https://${MAIL_HOSTNAME}
STALWART_RECOVERY_ADMIN=admin:${STALWART_ADMIN_PASSWORD}
EOF
chown root:stalwart /etc/stalwart/stalwart.env
chmod 0640 /etc/stalwart/stalwart.env

# --- Backup config + scripts ------------------------------------------------
log "Installing backup/restore scripts"
cat > /etc/stalwart/backup.env <<EOF
BACKUP_DIR=${BACKUP_DIR}
BACKUP_RETENTION=${BACKUP_RETENTION}
EOF
chmod 0644 /etc/stalwart/backup.env
mkdir -p "$BACKUP_DIR"
install -m 0755 "$REPO_DIR/scripts/backup.sh" /usr/local/sbin/stalwart-backup.sh
install -m 0755 "$REPO_DIR/scripts/restore.sh" /usr/local/sbin/stalwart-restore.sh

# --- systemd units ----------------------------------------------------------
log "Installing systemd units"
install -m 0644 "$REPO_DIR/systemd/stalwart.service"        /etc/systemd/system/stalwart.service
install -m 0644 "$REPO_DIR/systemd/mail-stack.service"      /etc/systemd/system/mail-stack.service
install -m 0644 "$REPO_DIR/systemd/stalwart-backup.service" /etc/systemd/system/stalwart-backup.service
# Render the backup schedule into the timer.
sed "s|^OnCalendar=.*|OnCalendar=${BACKUP_ONCALENDAR}|" \
  "$REPO_DIR/systemd/stalwart-backup.timer" > /etc/systemd/system/stalwart-backup.timer

# --- Webmail stack (Caddy + Cypht) -----------------------------------------
log "Deploying webmail stack to /opt/mail-stack"
mkdir -p /opt/mail-stack
install -m 0644 "$REPO_DIR/docker/docker-compose.yml" /opt/mail-stack/docker-compose.yml
install -m 0644 "$REPO_DIR/docker/Dockerfile"         /opt/mail-stack/Dockerfile
install -m 0644 "$REPO_DIR/docker/Caddyfile"          /opt/mail-stack/Caddyfile
# Compose reads this .env for ${VAR} interpolation; Caddy reads CF_API_TOKEN etc.
umask 077
cat > /opt/mail-stack/.env <<EOF
DOMAIN=${DOMAIN}
MAIL_HOSTNAME=${MAIL_HOSTNAME}
WEBMAIL_HOSTNAME=${WEBMAIL_HOSTNAME}
ACME_EMAIL=${ADMIN_EMAIL}
CF_API_TOKEN=${CF_API_TOKEN}
EOF
umask 022

# --- Start everything -------------------------------------------------------
log "Enabling services"
systemctl daemon-reload
systemctl enable --now stalwart.service
systemctl enable --now stalwart-backup.timer
# Builds the custom Caddy image on first start; pulls Cypht.
systemctl enable --now mail-stack.service

cat <<EOF

===========================================================================
 setup.sh finished.

 Next steps (see docs/DEPLOY.md for detail):
   1. Point DNS at this host's public IP and forward router ports
      25, 465, 587, 993, 443, 8443  ->  this VM. (Port 80 NOT needed; DNS-01.)
   2. Tunnel to the first-boot wizard:
        ssh -L 8080:localhost:8080 <user>@<this-host>
        open http://localhost:8080/admin     (login: admin / your STALWART_ADMIN_PASSWORD)
   3. In the wizard set: filesystem blob store at /var/lib/stalwart/blobs,
      RocksDB data at /var/lib/stalwart/data, ACME via DNS-01 (Cloudflare token),
      and the Brevo outbound relay.
   4. Create your accounts, mirror the admin password, then remove the
      STALWART_RECOVERY_ADMIN line and restart stalwart.

 Backups: nightly via stalwart-backup.timer -> ${BACKUP_DIR}
   manual: sudo systemctl start stalwart-backup.service
   restore: sudo /usr/local/sbin/stalwart-restore.sh [archive.tar.zst]
===========================================================================
EOF
