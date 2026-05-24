locals {
  cloud_init = templatefile("${path.module}/../cloud-init/stalwart.yaml.tftpl", {
    kv_name          = azurerm_key_vault.kv.name
    storage_account  = azurerm_storage_account.blobs.name
    blob_container   = var.blob_container
    mail_hostname    = var.mail_hostname
    webmail_hostname = var.webmail_hostname
    admin_email      = var.admin_email
  })
}

resource "azurerm_linux_virtual_machine" "mail" {
  name                  = "vm-${var.project}"
  location              = azurerm_resource_group.rg.location
  resource_group_name   = azurerm_resource_group.rg.name
  size                  = var.vm_size
  admin_username        = "azureuser"
  network_interface_ids = [azurerm_network_interface.mail.id]
  custom_data           = base64encode(local.cloud_init)

  admin_ssh_key {
    username   = "azureuser"
    public_key = var.ssh_public_key
  }

  os_disk {
    caching              = "ReadWrite"
    storage_account_type = "Premium_LRS"
    disk_size_gb         = var.os_disk_size_gb
  }

  source_image_reference {
    publisher = "Canonical"
    offer     = "ubuntu-24_04-lts"
    sku       = "server"
    version   = "latest"
  }

  identity {
    type = "SystemAssigned"
  }

  tags = local.tags
}
