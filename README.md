# mail-on-azure (homelab branch)

Self-hosted [Stalwart Mail Server](https://stalw.art/) on a **single generic VM**
(originally Azure; this branch targets a Proxmox/home VM). Message blobs and
metadata live on the VM's local disk, [Brevo](https://www.brevo.com/) is the
outbound SMTP smart host, and TLS certificates are issued via **ACME DNS-01
through Cloudflare** so no inbound port 80 is required.

> Looking for the Azure deployment (Terraform + blobfuse2 + Key Vault)? That
> lives on the `main` branch.

## Architecture

```
Internet
   │  25 / 465 / 587 / 993 / 443 / 8443 inbound
   │  (forward these router ports to the VM; port 80 NOT needed — DNS-01)
   ▼
Ubuntu 24.04 VM (Proxmox guest)
   ├── Stalwart Mail Server (systemd, user: stalwart)
   │      ├── data / fts / lookup: RocksDB at /var/lib/stalwart/data
   │      └── blob: filesystem at  /var/lib/stalwart/blobs   (local disk)
   ├── Caddy + Cypht webmail (docker compose, :8443)
   └── stalwart-backup.timer  →  nightly tar of /var/lib/stalwart

   │  ACME DNS-01                         │  587 outbound (STARTTLS + PLAIN)
   ▼                                      ▼
Cloudflare DNS  ◄── certs                Brevo  ──►  recipients
```

All mail state lives under `/var/lib/stalwart`, so a backup is a single
compressed archive of that directory — see [`scripts/backup.sh`](scripts/backup.sh).

> **Stalwart boots in *bootstrap mode*.** The static `config.json` is written
> by the daemon on first run; listener ports only come up *after* you complete
> the setup wizard. Reach the bootstrap UI via an SSH tunnel to port 8080. See
> [`docs/DEPLOY.md`](docs/DEPLOY.md) for the wizard values (listeners, ACME
> DNS-01, blob store, Brevo relay).

## Layout

```
mail-on-azure/
├── setup.sh            # idempotent installer — run on the VM
├── config.env.example  # copy to config.env, fill in, keep out of git
├── systemd/            # stalwart, mail-stack, backup service + timer units
├── scripts/            # backup.sh / restore.sh
├── docker/             # Caddy (Cloudflare DNS plugin) + Cypht webmail stack
└── docs/
    ├── DEPLOY.md       # step-by-step walkthrough
    └── DNS.md          # MX / SPF / DKIM / DMARC reference
```

## Quick start

1. Create an Ubuntu 24.04 VM in Proxmox and note its public IP (assumed static).
2. At Cloudflare, create a scoped API token (`Zone:DNS:Edit` on your zone) and
   point the A records at the VM's public IP (see [`docs/DNS.md`](docs/DNS.md)).
3. Forward router ports `25, 465, 587, 993, 443, 8443` to the VM.
4. On the VM: clone this repo, `cp config.env.example config.env`, fill it in,
   then `sudo ./setup.sh`.
5. Complete Stalwart's first-boot wizard over an SSH tunnel (port 8080).

Full walkthrough: [`docs/DEPLOY.md`](docs/DEPLOY.md).

## Backup & restore

`setup.sh` installs a nightly `stalwart-backup.timer` that snapshots
`/var/lib/stalwart` to `BACKUP_DIR` (default `/var/backups/stalwart`), keeping
`BACKUP_RETENTION` archives.

```sh
sudo systemctl start stalwart-backup.service          # backup now
sudo /usr/local/sbin/stalwart-restore.sh              # restore newest archive
sudo /usr/local/sbin/stalwart-restore.sh /path/to/stalwart-YYYYmmdd-HHMMSS.tar.zst
```

For a single mailbox rather than a full restore, use Stalwart's CLI import
(`stalwart-cli import account ...`) — see [`docs/DEPLOY.md`](docs/DEPLOY.md).

## Known limitations

- Single VM — no HA. Sufficient for a lab.
- Outbound mail is relayed via Brevo (free tier: 300 emails/day).
- **Receiving mail** requires inbound port 25 to reach the VM. Many residential
  ISPs block inbound 25; if yours does, inbound delivery to your domain won't
  work without a relay/tunnel. Outbound (via Brevo) is unaffected.
- Backups briefly stop Stalwart (a few seconds) for a consistent snapshot.
