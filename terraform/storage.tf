resource "azurerm_storage_account" "blobs" {
  name                       = var.storage_account_name
  resource_group_name        = azurerm_resource_group.rg.name
  location                   = azurerm_resource_group.rg.location
  account_tier                    = "Standard"
  account_replication_type        = "LRS"
  min_tls_version                 = "TLS1_2"
  https_traffic_only_enabled      = true
  allow_nested_items_to_be_public = false

  # Tenant policy disallows shared-key data-plane auth. We mount with the VM's
  # managed identity via blobfuse2 instead.
  shared_access_key_enabled = false

  blob_properties {
    versioning_enabled = true
  }

  tags = local.tags
}

resource "azurerm_storage_container" "mail" {
  name                  = var.blob_container
  storage_account_id    = azurerm_storage_account.blobs.id
  container_access_type = "private"
}

resource "azurerm_role_assignment" "blob_data_contrib_vm" {
  scope                = azurerm_storage_account.blobs.id
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azurerm_linux_virtual_machine.mail.identity[0].principal_id
}
