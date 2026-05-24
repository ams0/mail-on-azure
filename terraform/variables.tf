variable "project" {
  type        = string
  default     = "mail-on-azure"
  description = "Short prefix used for resource names."
}

variable "location" {
  type        = string
  default     = "swedencentral"
  description = "Azure region."
}

variable "domain" {
  type        = string
  default     = "letsclaude.com"
  description = "Mail domain (the part after the @ in user addresses)."
}

variable "mail_hostname" {
  type        = string
  default     = "mail.letsclaude.com"
  description = "FQDN of the mail server. Must resolve to the VM public IP."
}

variable "webmail_hostname" {
  type        = string
  default     = "webmail.letsclaude.com"
  description = "FQDN of the Cypht webmail (served via Caddy on port 8443). Must resolve to the VM public IP for Caddy's ACME http-01 challenge to succeed."
}

variable "admin_email" {
  type        = string
  description = "Used for ACME registration and as the Stalwart admin contact."
}

variable "ssh_public_key" {
  type        = string
  description = "Public key authorised for the 'azureuser' Linux account on the VM."
}

variable "ssh_allowed_cidr" {
  type        = string
  default     = "0.0.0.0/0"
  description = "CIDR allowed to reach SSH (port 22). Tighten after first deploy."
}

variable "vm_size" {
  type        = string
  default     = "Standard_B2s"
  description = "Azure VM SKU. B2s is the smallest realistic size for a mail server."
}

variable "os_disk_size_gb" {
  type        = number
  default     = 64
  description = "OS disk size in GB. Mail metadata (RocksDB) lives here; blobs live in Azure Blob Storage."
}

variable "storage_account_name" {
  type        = string
  description = "Globally-unique storage account name (3-24 chars, lowercase alphanumerics)."

  validation {
    condition     = can(regex("^[a-z0-9]{3,24}$", var.storage_account_name))
    error_message = "Must be 3-24 lowercase letters/digits, no hyphens."
  }
}

variable "blob_container" {
  type        = string
  default     = "stalwart-mail"
  description = "Blob container name. Also acts as the S3 'bucket' name via s3proxy."
}

variable "brevo_smtp_user" {
  type        = string
  description = "Brevo SMTP login (the email address shown on the Brevo SMTP & API page)."
}

variable "brevo_smtp_password" {
  type        = string
  sensitive   = true
  description = "Brevo SMTP key (NOT your Brevo account password)."
}

variable "stalwart_admin_password" {
  type        = string
  sensitive   = true
  description = "Initial password for the Stalwart 'admin' web user. Change it on first login."
}
