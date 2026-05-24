resource "random_string" "kv_suffix" {
  length  = 6
  upper   = false
  special = false
  numeric = true
}

resource "azurerm_key_vault" "kv" {
  name                       = "kv-mail-${random_string.kv_suffix.result}"
  location                   = azurerm_resource_group.rg.location
  resource_group_name        = azurerm_resource_group.rg.name
  tenant_id                  = data.azurerm_client_config.current.tenant_id
  sku_name                   = "standard"
  rbac_authorization_enabled = true
  soft_delete_retention_days = 7
  purge_protection_enabled   = false
  tags                       = local.tags
}

# The operator running terraform needs to write the initial secrets.
resource "azurerm_role_assignment" "kv_admin_self" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets Officer"
  principal_id         = data.azurerm_client_config.current.object_id
}

# The VM's managed identity needs to read them at boot.
resource "azurerm_role_assignment" "kv_reader_vm" {
  scope                = azurerm_key_vault.kv.id
  role_definition_name = "Key Vault Secrets User"
  principal_id         = azurerm_linux_virtual_machine.mail.identity[0].principal_id
}

resource "azurerm_key_vault_secret" "brevo_password" {
  name         = "brevo-smtp-password"
  value        = var.brevo_smtp_password
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_role_assignment.kv_admin_self]
}

resource "azurerm_key_vault_secret" "stalwart_admin" {
  name         = "stalwart-admin-password"
  value        = var.stalwart_admin_password
  key_vault_id = azurerm_key_vault.kv.id
  depends_on   = [azurerm_role_assignment.kv_admin_self]
}
