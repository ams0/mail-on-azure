# Deploy (homelab / Proxmox)

End-to-end walkthrough for the `homelab` branch: Stalwart on a generic Ubuntu
VM, local-disk storage, Brevo outbound relay, and ACME DNS-01 via Cloudflare.

## 0. Prerequisites

- A Proxmox cluster (or any hypervisor) and an **Ubuntu 24.04 VM** with a
  routable public IP (assumed static). Give it ≥ 2 vCPU / 2 GB RAM and enough
  disk for your mail (metadata + all blobs live on local disk now).
- The domain `letsclaude.com` on **Cloudflare**.
- A **Brevo** account (https://app.brevo.com) for outbound SMTP — free signup.
- SSH access to the VM as a sudo-capable user.

## 1. Cloudflare API token (for DNS-01)

ACME DNS-01 lets Stalwart and Caddy prove domain ownership over DNS instead of
HTTP, so you don't need inbound port 80.

1. Cloudflare dashboard → **My Profile → API Tokens → Create Token**.
2. Use the **Edit zone DNS** template, scoped to the `letsclaude.com` zone.
3. Copy the token — this is `CF_API_TOKEN` in `config.env`.

## 2. Brevo SMTP credentials

1. Sign in at https://app.brevo.com → **SMTP & API → SMTP** tab.
2. Note the **login** (the email shown) — this is the relay username.
3. **Generate a new SMTP key**, copy the value (starts with `xkeysib-`) — this
   is the relay password. You'll type both into the Stalwart wizard (step 6).

## 3. DNS records

At Cloudflare, publish (see [`DNS.md`](DNS.md) for the full reference):

- `mail.letsclaude.com` → A → `<vm_public_ip>`  (DNS-only / grey cloud)
- `webmail.letsclaude.com` → A → `<vm_public_ip>`  (DNS-only / grey cloud)
- `letsclaude.com` → MX 10 → `mail.letsclaude.com.`
- `letsclaude.com` → TXT → `v=spf1 include:spf.brevo.com ip4:<vm_public_ip> ~all`
- `_dmarc.letsclaude.com` → TXT → `v=DMARC1; p=quarantine; rua=mailto:admin@letsclaude.com; adkim=s; aspf=s`

> **Grey-cloud the A records.** Cloudflare's orange-cloud proxy doesn't pass
> SMTP/IMAP and would hide the real IP from ACME validation. DKIM is added in
> step 7.

## 4. Router / firewall port forwarding

Forward these inbound ports to the VM. **Port 80 is not needed** (DNS-01):

| Port | Purpose                          |
|------|----------------------------------|
| 25   | inbound SMTP (receiving mail)    |
| 465  | submissions (implicit TLS)       |
| 587  | submission (STARTTLS)            |
| 993  | IMAPS                            |
| 443  | Stalwart admin / JMAP / autoconfig |
| 8443 | Cypht webmail (via Caddy)        |

> Many residential ISPs block **inbound port 25**. If yours does, you can still
> *send* (via Brevo) but won't *receive* mail directly. Check with your ISP.

## 5. Run setup.sh

On the VM:

```sh
git clone <this-repo> mail-on-azure && cd mail-on-azure
git checkout homelab
cp config.env.example config.env
chmod 600 config.env
$EDITOR config.env        # fill in hostnames, admin password, CF_API_TOKEN, etc.
sudo ./setup.sh
```

`setup.sh` installs Docker + Stalwart, creates `/var/lib/stalwart/{data,blobs}`,
writes the recovery-admin env, installs the systemd units (including the nightly
backup timer), and brings up the Caddy + Cypht webmail stack. It's idempotent —
re-run it after editing `config.env`.

## 6. Complete the setup wizard

Stalwart starts in *bootstrap mode* on port 8080 the first time (no
`config.json` yet). Tunnel to it:

```sh
ssh -L 8080:localhost:8080 <user>@<vm_public_ip>
# then in your browser:
open http://localhost:8080/admin
```

Log in as `admin` with `STALWART_ADMIN_PASSWORD` from `config.env` (pinned via
`STALWART_RECOVERY_ADMIN` in `/etc/stalwart/stalwart.env`). In the wizard:

| Section        | Setting                                                                          |
|----------------|----------------------------------------------------------------------------------|
| Server         | Hostname = `mail.letsclaude.com`                                                 |
| Listeners      | Enable smtp/25, submissions/465, submission/587, imaps/993, https/443           |
| TLS / ACME     | Let's Encrypt, contact `admin@letsclaude.com`, **challenge = DNS-01**, provider **Cloudflare**, secret = your `CF_API_TOKEN` |
| Data store     | RocksDB at `/var/lib/stalwart/data`                                              |
| Blob store     | **Filesystem at `/var/lib/stalwart/blobs`** (local disk — no Azure Blob)         |
| Domains        | Add `letsclaude.com`; generate a DKIM key                                        |
| Outbound relay | SMTP relay to `smtp-relay.brevo.com:587`, STARTTLS, PLAIN auth, with the Brevo login + SMTP key from step 2 |

Save and reload — Stalwart drops out of bootstrap mode and binds the real
listener ports. The admin UI moves to `https://mail.letsclaude.com/`.

> If the wizard doesn't offer Cloudflare DNS-01 in your Stalwart version, set
> the ACME provider in the admin UI under **Settings → TLS → ACME** afterwards,
> or fall back to TLS-ALPN-01 on port 443 (which you've already forwarded).

## 7. DKIM + Brevo domain auth

Two DKIM keys end up published — one for Stalwart, one for Brevo's relay.

### Stalwart DKIM

Admin UI → **Domains → letsclaude.com → DKIM → Generate**. Copy the selector +
public key and publish at Cloudflare:

```
<selector>._domainkey.letsclaude.com.   TXT   "v=DKIM1; k=rsa; p=<public-key>"
```

### Brevo DKIM

Brevo dashboard → **Senders & IPs → Domains → Add a domain → letsclaude.com**.
Brevo prints two TXT records (DKIM + brevo-code); publish both, then click
**Authenticate this domain**.

## 8. Smoke test

```sh
swaks --to you@example.com --from test@letsclaude.com \
      --server mail.letsclaude.com --port 587 \
      --auth-user admin@letsclaude.com --auth-password '<your password>' \
      --tls
```

On the receiving end look for `Received-SPF: pass` and
`Authentication-Results: ... dkim=pass ... dmarc=pass`.

## 9. Create users / revoke the recovery admin

In the admin UI: **Management → Accounts → Add** — create your ~10 accounts.

Then remove the bootstrap recovery credential:

```sh
sudo sed -i '/^STALWART_RECOVERY_ADMIN=/d' /etc/stalwart/stalwart.env
sudo systemctl restart stalwart
```

**Critical gotcha:** `STALWART_RECOVERY_ADMIN` is an in-memory bootstrap user
with no mailbox. While it stays in the env file it **shadows** the real
`admin@letsclaude.com`: SMTP delivery still routes to the real account's INBOX,
but every IMAP/JMAP login as `admin` lands on the empty in-memory user — so
Cypht/Outlook show an empty mailbox even when mail is arriving. Set the same
password on the real admin account (`x:Account/set` / the admin UI) **before**
removing the recovery line, or you'll lock yourself out.

## 10. Webmail (Cypht)

`setup.sh` runs a Caddy + Cypht stack via docker compose. Caddy gets its cert
via **DNS-01** (the image is built with the `caddy-dns/cloudflare` plugin) and
serves webmail on `:8443`:

```
https://webmail.letsclaude.com:8443/
```

Cypht authenticates logins **directly against Stalwart's IMAP** (`AUTH_TYPE=IMAP`,
port 993) — there is no separate Cypht user DB. Log in with the same credentials
as Outlook/Thunderbird:

| Field    | Value                                                       |
|----------|-------------------------------------------------------------|
| Username | `admin` (local-part only — **not** `admin@letsclaude.com`)  |
| Password | Stalwart account password                                   |

`DEFAULT_SMTP_SERVER` is pre-filled with `mail.letsclaude.com:587` (STARTTLS) so
sending works out of the box. The Caddyfile preserves the original `Host:` (with
port `8443`) so Cypht's CSRF origin check doesn't kill the session after login.

Cypht stores users + attachments in docker volumes (`cypht_users`,
`cypht_attachments`). Reset with `docker compose down -v` in `/opt/mail-stack`.

## 11. Backups

The nightly `stalwart-backup.timer` archives `/var/lib/stalwart` (RocksDB +
blobs = every account) to `BACKUP_DIR`:

```sh
sudo systemctl list-timers stalwart-backup.timer   # confirm it's scheduled
sudo systemctl start stalwart-backup.service        # back up now
ls -lh /var/backups/stalwart                         # see archives
```

### Restore (full)

```sh
sudo /usr/local/sbin/stalwart-restore.sh                 # newest archive
sudo /usr/local/sbin/stalwart-restore.sh /var/backups/stalwart/stalwart-<ts>.tar.zst
```

This stops Stalwart, moves the current `/var/lib/stalwart` aside to
`…bak-<ts>`, extracts the archive, fixes ownership, and restarts.

### Restore (single account)

For one mailbox, export it from a running/old server and import with Stalwart's
CLI (no full overwrite):

```sh
# export an account's mail to Maildir/mbox elsewhere, then:
stalwart-cli -u http://localhost:8080 -c <ADMIN_PASSWORD> \
  import account <account> /path/to/export
```

> Adjust to your Stalwart version's `stalwart-cli` syntax (`stalwart-cli --help`).
> The full-archive restore above is the reliable path for "restore everything".

## Troubleshooting

| Symptom                                  | Likely cause                                                                       |
|------------------------------------------|------------------------------------------------------------------------------------|
| `setup.sh` fails downloading Stalwart    | Pin `STALWART_VERSION` in `config.env` to a known release tag and re-run           |
| Stalwart UI not on :8080                 | Bootstrap already completed; UI moved to `https://<mail_hostname>/`                |
| Stalwart fails: `Failed to parse data store settings` | Partial `config.json`. `sudo systemctl stop stalwart; sudo rm /etc/stalwart/config.json; sudo systemctl start stalwart` to re-enter bootstrap |
| ACME never issues                        | Wrong/expired `CF_API_TOKEN`, A record orange-clouded, or token lacks `Zone:DNS:Edit`. Check `journalctl -u stalwart` / `docker logs caddy` |
| `docker compose` build fails on Caddy    | No network for `xcaddy build`, or Docker not running. `cd /opt/mail-stack && docker compose build --no-cache caddy` |
| Outbound mail bounces with auth failure  | Wrong Brevo SMTP key (used the account password instead of the SMTP key)           |
| Mails arrive but DKIM fails              | DKIM TXT not yet propagated, or selector mismatch                                  |
| Can't receive mail at all                | ISP blocking inbound port 25, or router port-forward missing                       |

Logs to read first:

```sh
sudo journalctl -u stalwart -f          # mail server
sudo journalctl -u mail-stack -f        # webmail stack bring-up
cd /opt/mail-stack && docker compose logs -f caddy cypht
sudo systemctl status stalwart-backup.timer
```

## Tear down

```sh
sudo systemctl disable --now mail-stack.service stalwart.service stalwart-backup.timer
cd /opt/mail-stack && sudo docker compose down -v
sudo rm -rf /var/lib/stalwart /opt/stalwart /opt/mail-stack /etc/stalwart
```

(Keep a backup archive first if you want the mail.)
