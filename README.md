# mail-on-azure

Self-hosted [Stalwart Mail Server](https://stalw.art/) on a single Azure VM,
with Azure Blob Storage as the message blob backend (mounted via
[blobfuse2](https://github.com/Azure/azure-storage-fuse) using the VM's
managed identity) and Brevo as the outbound SMTP smart host. Azure blocks
port 25 outbound on most subscriptions, so direct sending isn't an option —
Brevo relays it.

## Architecture

```
Internet
   │  25 / 465 / 587 / 993 / 80 / 443 inbound
   ▼
Azure VM (Ubuntu 24.04 LTS, Standard_B2s)
   ├── Stalwart Mail Server (systemd, user: stalwart)
   │      ├── data / fts / lookup: RocksDB at /var/lib/stalwart/data
   │      └── blob: filesystem at /var/lib/stalwart/blobs  ──┐
   └── blobfuse2 (systemd, root)  ────────────────────────────┘
              │  managed identity → Storage Blob Data Contributor
              ▼
        Azure Blob Storage  (container: stalwart-mail)

   │  587 outbound (STARTTLS + PLAIN auth)
   ▼
Brevo  ──►  recipients
```

Brevo SMTP password and the initial admin password live in Azure Key Vault.
The VM uses a system-assigned managed identity to (a) mount blob storage and
(b) fetch the admin password at first boot. No storage account keys anywhere.

> **Stalwart v0.16 boots in *bootstrap mode*.** The static `config.json` is
> written by the daemon itself on first run; listener ports (25/465/587/993/
> 80/443) only come up *after* you complete the setup wizard. Reach the
> bootstrap UI via SSH tunnel to port 8080. See [`docs/DEPLOY.md`](docs/DEPLOY.md)
> for the wizard values (listeners, ACME, blob store, Brevo relay).

TLS is handled by Stalwart's built-in ACME (Let's Encrypt) on ports 80/443.

## Layout

```
mail-on-azure/
├── terraform/      # Azure infrastructure
├── cloud-init/     # VM bootstrap (Stalwart + blobfuse2 + Caddy + Cypht)
├── docker/         # Caddy + Cypht webmail stack (docker-compose)
└── docs/
    ├── DEPLOY.md   # step-by-step walkthrough
    └── DNS.md      # MX / SPF / DKIM / DMARC reference
```

## Quick start

1. Copy `terraform/terraform.tfvars.example` to `terraform/terraform.tfvars`
   and fill it in (SSH key, Brevo credentials, admin password, storage account
   name).
2. `cd terraform && terraform init && terraform apply`
3. Publish the DNS records printed by `terraform output dns_records` at your
   registrar.
4. Wait ~2 minutes for ACME, then open `https://mail.letsclaude.com/` and log
   in as `admin`.

Full walkthrough: [`docs/DEPLOY.md`](docs/DEPLOY.md).

## Known limitations

- Single VM — no HA. Sufficient for a lab.
- Azure Blob via blobfuse2 adds latency vs a local disk, especially for
  many small files. Acceptable for a lab; review for higher-volume use.
- Outbound mail is relayed via Brevo. The free tier is 300 emails/day.
- SSH is open to `0.0.0.0/0` by default. Lock down `ssh_allowed_cidr` in
  `terraform.tfvars` after the first deploy.
- The Stalwart config in `config/stalwart.toml.tftpl` targets a recent
  Stalwart release; review it against the version actually pinned by the
  install script before relying on it in production.
