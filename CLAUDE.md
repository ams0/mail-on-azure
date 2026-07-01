# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## What this is

Infrastructure-as-code for a self-hosted [Stalwart Mail Server](https://stalw.art/)
on a **single generic VM**. There is no application code to build or test — the
repo is a bash installer (`setup.sh`), systemd units, helper scripts, a
docker-compose webmail stack, and docs.

**Branches matter:** `main` targets **Azure** (Terraform + cloud-init + blobfuse2
+ Key Vault + managed identity). This `homelab` branch targets a **generic
Ubuntu 24.04 VM** (e.g. a Proxmox guest): no Azure, blobs on local disk, secrets
in a local `config.env`, TLS via ACME **DNS-01 through Cloudflare**. If you're
asked about Azure specifics, check you're reasoning about the right branch.

## Commands

All operations run on the VM (the repo is cloned there):

```sh
cp config.env.example config.env   # then edit; gitignored, chmod 600
sudo ./setup.sh                    # idempotent installer — safe to re-run
bash -n setup.sh                   # syntax-check scripts before deploying

# Operate
sudo journalctl -u stalwart -f                 # mail server
sudo journalctl -u mail-stack -f               # Caddy + Cypht bring-up
cd /opt/mail-stack && docker compose logs -f   # webmail stack
sudo systemctl list-timers stalwart-backup.timer

# Backup / restore (see scripts/)
sudo systemctl start stalwart-backup.service    # back up now
sudo /usr/local/sbin/stalwart-restore.sh        # restore newest archive
```

Reach the **bootstrap** wizard (first boot only, before the wizard is done):

```sh
ssh -L 8080:localhost:8080 <user>@<vm_ip>   # then open http://localhost:8080/admin
```

## Architecture (the big picture)

Everything is installed by **`setup.sh`** on an existing VM (no cloud
provisioning on this branch). It:

1. Installs Docker (official repo) and the latest **Stalwart** binary to
   `/opt/stalwart/bin`.
2. Creates the `stalwart` system user and `/var/lib/stalwart/{data,blobs}` —
   **both RocksDB metadata and message blobs live on local disk** (the Azure
   Blob + blobfuse2 layer from `main` is gone). This is the key simplification:
   all mail state is under one directory, so backup = archive that tree.
3. Renders secrets/config from `config.env` into `/etc/stalwart/stalwart.env`
   (recovery admin), `/etc/stalwart/backup.env`, and `/opt/mail-stack/.env`
   (compose + Caddy). **There is no Key Vault** — `config.env` is the source of
   secrets and is gitignored.
4. Installs systemd units from `systemd/` and the backup/restore scripts from
   `scripts/` to `/usr/local/sbin/`, then enables `stalwart.service`,
   `mail-stack.service`, and `stalwart-backup.timer`.

Data path: Stalwart keeps metadata/FTS/lookup in RocksDB (`/var/lib/stalwart/data`)
and message blobs on the local filesystem (`/var/lib/stalwart/blobs`). Outbound
mail relays through **Brevo** (`smtp-relay.brevo.com:587`, STARTTLS + PLAIN) —
Azure-blocked port 25 isn't the reason here, but Brevo handles deliverability/PTR.
TLS for Stalwart and for Caddy is issued via **ACME DNS-01 with Cloudflare**, so
no inbound port 80 is required.

### docker/ ↔ deployment

`docker/` (docker-compose.yml, Dockerfile, Caddyfile) is the source of truth;
`setup.sh` copies these to `/opt/mail-stack/`. Unlike `main` (which inlined them
into cloud-init), here they are copied verbatim — edit them in `docker/` and
re-run `setup.sh`. The Caddy image is **built locally** (`docker/Dockerfile`,
`caddy:2-builder-alpine` + `xcaddy --with caddy-dns/cloudflare`) because the
stock `caddy:2-alpine` has no DNS plugins and can't solve DNS-01.

### Config flows through env-var substitution

Hostnames/secrets are not hardcoded in the docker files: `docker-compose.yml`
interpolates `${MAIL_HOSTNAME}` etc. from `/opt/mail-stack/.env`, and `Caddyfile`
reads `{$WEBMAIL_HOSTNAME}` / `{$CF_API_TOKEN}` / `{$ACME_EMAIL}` from the
container environment. Both are populated from `config.env` by `setup.sh`.

### Bootstrap-mode caveat

Stalwart boots in **bootstrap mode**: it writes its own
`/etc/stalwart/config.json` and the real listener ports (25/465/587/993/443)
only come up *after* an operator completes the web setup wizard (see
`docs/DEPLOY.md` §6 for the exact wizard values — including the DNS-01/Cloudflare
ACME settings and the filesystem blob store). Until then the only UI is on port
8080 via SSH tunnel. This is why the repo ships no static Stalwart config.

## Conventions / gotchas that bite

- **Backups briefly stop `stalwart`** for a consistent RocksDB snapshot
  (`scripts/backup.sh`). It uses a trap to guarantee the service restarts even on
  error. Archives are `zstd`-compressed tars of `/var/lib/stalwart`, retained by
  count (`BACKUP_RETENTION`). Restore moves the old tree aside (never deletes) to
  `…bak-<ts>`. For per-account restore, use `stalwart-cli import account`.
- **Cypht/SMTP TLS string:** `DEFAULT_SMTP_TLS` must be the literal `"starttls"`
  for port 587. The boolean `true`/`"true"` means *implicit* TLS (465 mode) and
  fails on a STARTTLS-only port. `DEFAULT_EMAIL_DOMAIN` must be set too, or Cypht
  synthesizes a From address from `HTTP_HOST` (which includes `:8443`) and
  Stalwart rejects it.
- **Caddy must forward the original `Host` with port**
  (`header_up Host {http.request.host}:{http.request.port}`) or Cypht's CSRF
  origin check kills the session right after login.
- **`STALWART_RECOVERY_ADMIN` shadows the real `admin` account** for IMAP/JMAP
  login (in-memory user, no mailbox), while SMTP still delivers to the real
  account. Before removing the recovery env line, set the same password on the
  real account or you lock yourself out. Webmail/IMAP username is bare `admin`,
  not `admin@letsclaude.com`. See `docs/DEPLOY.md` §9.
- **DNS A records must be Cloudflare DNS-only (grey cloud).** Orange-cloud proxy
  breaks SMTP/IMAP and hides the origin. DNS-01 still issues certs regardless.
- **Inbound port 25** must reach the VM to *receive* mail; many home ISPs block
  it. Outbound via Brevo is unaffected. Port 80 is intentionally unused.

## Secrets

`config.env` (gitignored; only `config.env.example` is committed) holds the
Cloudflare API token, the Stalwart recovery-admin password, and Brevo references.
Never hardcode them in committed files or echo them into the repo.

## Docs

- `docs/DEPLOY.md` — full homelab walkthrough: Cloudflare token, DNS, router
  port-forwarding, `setup.sh`, the wizard values, backups, troubleshooting.
- `docs/DNS.md` — A / MX / SPF / DKIM (Stalwart's *and* Brevo's) / DMARC for
  Cloudflare.
