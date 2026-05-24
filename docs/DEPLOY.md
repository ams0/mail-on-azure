# Deploy

End-to-end walkthrough. Start to finish is ~30 minutes, plus DNS propagation.

## 0. Prerequisites

- An Azure subscription and the `az` CLI logged in (`az login`).
- Terraform ≥ 1.6.
- The domain `letsclaude.com` managed at a DNS provider you can edit.
- An SSH keypair (`ssh-keygen -t ed25519`).
- A Brevo account (https://app.brevo.com) — free signup.

## 1. Get Brevo SMTP credentials

1. Sign in at https://app.brevo.com.
2. Open **SMTP & API** → **SMTP** tab.
3. Note the **login** (the email shown there) — this is `brevo_smtp_user`.
4. Click **Generate a new SMTP key**, name it `mail-on-azure`, copy the
   generated value — this is `brevo_smtp_password` (starts with `xkeysib-`).

You'll authenticate the domain in Brevo later (step 6), once DNS resolves.

## 2. Fill in tfvars

```sh
cd terraform
cp terraform.tfvars.example terraform.tfvars
$EDITOR terraform.tfvars
```

Required fields:

| Field                     | Notes                                                              |
|---------------------------|--------------------------------------------------------------------|
| `admin_email`             | e.g. `admin@letsclaude.com`                                        |
| `ssh_public_key`          | Paste `cat ~/.ssh/id_ed25519.pub`                                  |
| `storage_account_name`    | Globally unique, 3–24 lowercase alphanumerics                      |
| `brevo_smtp_user`         | From step 1                                                        |
| `brevo_smtp_password`     | From step 1                                                        |
| `stalwart_admin_password` | Pick a long random string — used to log in to the Stalwart admin UI |

## 3. Apply

```sh
terraform init
terraform apply
```

When it finishes, capture the outputs:

```sh
terraform output public_ip
terraform output dns_records
```

## 4. Publish DNS

At your DNS provider, add the records printed by `terraform output dns_records`:

- `mail.letsclaude.com` → A → `<public_ip>`
- `webmail.letsclaude.com` → A → `<public_ip>`
- `letsclaude.com` → MX 10 → `mail.letsclaude.com.`
- `letsclaude.com` → TXT → `v=spf1 include:spf.brevo.com ip4:<public_ip> ~all`
- `_dmarc.letsclaude.com` → TXT → `v=DMARC1; p=quarantine; rua=mailto:admin@letsclaude.com; adkim=s; aspf=s`

DKIM is added in step 6 once Stalwart has generated the key.

## 5. Wait for cloud-init, then reach the bootstrap UI

Stalwart v0.16 starts in *bootstrap mode* on port 8080 the first time it runs
(no `config.json` exists yet). Listeners on 25/465/587/993/80/443 are NOT
active until you complete setup via the web wizard.

Watch the boot finish, then tunnel to the bootstrap port:

```sh
ssh azureuser@<public_ip> 'sudo cloud-init status --wait'

# In another terminal, forward 8080 to your laptop:
ssh -L 8080:localhost:8080 azureuser@<public_ip>

# In your browser:
open http://localhost:8080/admin
```

Log in as `admin` with the `stalwart_admin_password` from `terraform.tfvars`
(it's pinned via `STALWART_RECOVERY_ADMIN` in `/etc/stalwart/stalwart.env`).

## 6. Complete the setup wizard

In the bootstrap UI you configure everything the static config used to
contain. The Stalwart wizard walks you through it; the values to use here:

| Section            | Setting                                                                 |
|--------------------|-------------------------------------------------------------------------|
| Server             | Hostname = `mail.letsclaude.com`                                        |
| Listeners          | Enable smtp/25, submissions/465, submission/587, imaps/993, http/80, https/443 |
| TLS                | ACME (Let's Encrypt), contact `admin@letsclaude.com`, http-01, host `mail.letsclaude.com` |
| Data store         | RocksDB at `/var/lib/stalwart/data`                                     |
| Blob store         | Filesystem at `/var/lib/stalwart/blobs` (this is the blobfuse2 mount)   |
| Domains            | Add `letsclaude.com`; generate a DKIM key                               |
| Outbound relay     | SMTP relay to `smtp-relay.brevo.com:587`, STARTTLS, PLAIN auth          |

Retrieve the Brevo SMTP password when prompted:

```sh
az keyvault secret show --vault-name $(terraform -chdir=terraform output -raw key_vault_name) \
  --name brevo-smtp-password --query value -o tsv
```

Once you save and reload, Stalwart drops out of bootstrap mode and binds the
real listener ports. The admin UI moves to `https://mail.letsclaude.com/`.

## 7. DKIM + Brevo domain auth

Two DKIM keys end up published — one for your Stalwart server (inbound +
local signing), one for Brevo's outbound relay.

### Stalwart DKIM

In the Stalwart admin UI: **Domains → letsclaude.com → DKIM → Generate**.
Copy the selector + public key and publish:

```
<selector>._domainkey.letsclaude.com.   TXT   "v=DKIM1; k=rsa; p=<public-key>"
```

### Brevo DKIM

In Brevo's dashboard: **Senders & IPs → Domains → Add a domain →
letsclaude.com**. Brevo prints two TXT records (DKIM + brevo-code). Publish
both, then click **Authenticate this domain**.

## 8. Smoke test

```sh
# From your laptop, after DNS + DKIM are live:
swaks --to you@example.com --from test@letsclaude.com \
      --server mail.letsclaude.com --port 587 \
      --auth-user admin@letsclaude.com --auth-password '<your password>' \
      --tls
```

On the receiving end, look for:

- `Received-SPF: pass`
- `Authentication-Results: ... dkim=pass ... dmarc=pass`

## 9. Create your real users

In the Stalwart admin UI: **Management → Accounts → Add**. Then **revoke**
the bootstrap `admin` recovery credential:

```
sudo sed -i '/^STALWART_RECOVERY_ADMIN=/d' /etc/stalwart/stalwart.env
sudo systemctl restart stalwart
```

**Critical gotcha:** `STALWART_RECOVERY_ADMIN` is an in-memory bootstrap user
with no mailbox. While it stays in the env file, it **shadows** the real
`admin@letsclaude.com` account: SMTP delivery still routes to the real
account's INBOX, but every IMAP/JMAP login as `admin` (with the recovery
password) lands you on the empty in-memory user, so Cypht and Outlook will
both show an empty mailbox even when mail is arriving. Make sure the real
admin account has the same password set on its `credentials/0.secret` via
`x:Account/set` *before* you remove the recovery line, or you'll be locked
out and need to bring recovery back to set it.

## 10. Webmail (Cypht)

The cloud-init brings up a Caddy + Cypht stack via docker-compose. Caddy
binds `:8443` for the public webmail and `:80` for ACME http-01 challenges
(Stalwart uses TLS-ALPN-01 on `:443` for its own cert, so port 80 is free).

Access webmail at:

```
https://webmail.letsclaude.com:8443/
```

Cypht is wired (`AUTH_TYPE=IMAP`) to authenticate logins directly against
Stalwart's IMAP on port 993. There is **no separate Cypht user database** —
log in with the same credentials Outlook/Thunderbird uses:

| Field        | Value                       |
|--------------|-----------------------------|
| Username     | `admin` (local-part only — **not** `admin@letsclaude.com`) |
| Password     | Stalwart account password   |

Cypht's `DEFAULT_SMTP_SERVER` is pre-filled with `mail.letsclaude.com:587`
(STARTTLS) so sending mail works out of the box once logged in.

**Reverse proxy gotcha:** the Caddyfile preserves the original `Host:` header
(with port `8443`) when proxying to Cypht. Without that, Cypht's CSRF origin
check destroys the session immediately after login because the browser's
`Origin: https://webmail.letsclaude.com:8443` doesn't match the upstream's
`HTTP_HOST` (no port). The relevant `header_up` lines live in
`cloud-init/stalwart.yaml.tftpl`.

The Cypht container stores users + attachments in named docker volumes
(`cypht_users`, `cypht_attachments`). Wipe with `docker compose down -v`
inside `/opt/mail-stack` if you want a fresh setup.

## Troubleshooting

| Symptom                                  | Likely cause                                                                       |
|------------------------------------------|------------------------------------------------------------------------------------|
| `cloud-init status` shows `error`        | `sudo cat /var/log/cloud-init-output.log` — usually a download URL or KV issue     |
| Stalwart starts but UI not on :8080      | Bootstrap already completed; UI moved to `https://<mail_hostname>/` once you finished the wizard |
| Stalwart fails: `Failed to parse data store settings` | The static config still expects the old TOML schema, or `config.json` got partial-written. Stop the service, `sudo rm /etc/stalwart/config.json`, restart |
| `blobfuse2` fails to mount               | Managed identity role hasn't propagated, or `Storage Blob Data Contributor` is missing on the storage account |
| ACME never issues                        | A record hasn't propagated, or port 80 isn't reachable. Test with `curl http://mail.letsclaude.com/.well-known/acme-challenge/test` |
| Outbound mail bounces with auth failure  | Wrong Brevo SMTP key, or you used your account password instead of the SMTP key   |
| Mails arrive but DKIM fails              | DKIM TXT not yet propagated, or selector mismatch                                  |
| Can't SSH                                | NSG: confirm `ssh_allowed_cidr` matches your current public IP                     |

Logs to read first:

```sh
sudo tail -f /var/log/cloud-init-output.log     # first boot
sudo journalctl -u stalwart -f                  # mail server
sudo journalctl -u blobfuse2 -f                 # blob mount
mount | grep blobfuse2                          # confirm the mount is live
```

## Tear down

```sh
cd terraform
terraform destroy
```

`purge_protection_enabled = false` on the Key Vault, so destroy is clean. If
you re-deploy under the same `kv-mail-<suffix>` name within 7 days, soft
delete will block creation — easiest fix is to run `terraform apply` again
(a new random suffix will be picked).
