output "public_ip" {
  description = "Static public IP of the mail VM. Point your mail_hostname A record here."
  value       = azurerm_public_ip.mail.ip_address
}

output "ssh_command" {
  description = "Convenience SSH command."
  value       = "ssh azureuser@${azurerm_public_ip.mail.ip_address}"
}

output "admin_url" {
  description = "Stalwart admin UI. Only reachable once DNS resolves and ACME has issued a cert."
  value       = "https://${var.mail_hostname}/"
}

output "key_vault_name" {
  description = "Key Vault holding storage / Brevo / admin secrets."
  value       = azurerm_key_vault.kv.name
}

output "dns_records" {
  description = "Records to publish at your DNS provider for the mail domain."
  value       = <<-EOT
    ;; --- Required ---
    ${var.mail_hostname}.        A      ${azurerm_public_ip.mail.ip_address}
    ${var.domain}.               MX 10  ${var.mail_hostname}.
    ${var.domain}.               TXT    "v=spf1 include:spf.brevo.com ip4:${azurerm_public_ip.mail.ip_address} ~all"
    _dmarc.${var.domain}.        TXT    "v=DMARC1; p=quarantine; rua=mailto:${var.admin_email}; adkim=s; aspf=s"

    ;; --- DKIM ---
    ;; Stalwart generates a DKIM keypair on first boot.
    ;; Retrieve the public key from the admin UI:
    ;;   https://${var.mail_hostname}/  →  Settings → Domains → ${var.domain} → DKIM
    ;; Then publish (replace <selector> and <value> with the values shown):
    ;;   <selector>._domainkey.${var.domain}.   TXT   "v=DKIM1; k=rsa; p=<value>"

    ;; --- Brevo domain auth ---
    ;; Brevo will print its own DKIM + tracking records when you authenticate the
    ;; domain in the Brevo dashboard (Senders & IPs → Domains). Add those too;
    ;; the SPF include above covers Brevo's sending range.
  EOT
}
