resource "azurerm_virtual_network" "vnet" {
  name                = "vnet-${var.project}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  address_space       = ["10.20.0.0/16"]
  tags                = local.tags
}

resource "azurerm_subnet" "mail" {
  name                 = "snet-mail"
  resource_group_name  = azurerm_resource_group.rg.name
  virtual_network_name = azurerm_virtual_network.vnet.name
  address_prefixes     = ["10.20.1.0/24"]
}

resource "azurerm_public_ip" "mail" {
  name                = "pip-${var.project}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  allocation_method   = "Static"
  sku                 = "Standard"
  domain_name_label   = replace(var.project, "_", "-")
  tags                = local.tags
}

resource "azurerm_network_security_group" "mail" {
  name                = "nsg-${var.project}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name
  tags                = local.tags
}

locals {
  inbound_rules = {
    ssh        = { priority = 1000, port = "22",  source = var.ssh_allowed_cidr }
    smtp       = { priority = 1010, port = "25",  source = "*" }
    http_acme  = { priority = 1020, port = "80",  source = "*" }
    https      = { priority = 1030, port = "443", source = "*" }
    smtps      = { priority = 1040, port = "465", source = "*" }
    submission = { priority = 1050, port = "587", source = "*" }
    imaps      = { priority = 1060, port = "993", source = "*" }
    webmail    = { priority = 1070, port = "8443", source = "*" }
  }
}

resource "azurerm_network_security_rule" "inbound" {
  for_each                    = local.inbound_rules
  name                        = "allow-${each.key}"
  priority                    = each.value.priority
  direction                   = "Inbound"
  access                      = "Allow"
  protocol                    = "Tcp"
  source_port_range           = "*"
  destination_port_range      = each.value.port
  source_address_prefix       = each.value.source
  destination_address_prefix  = "*"
  resource_group_name         = azurerm_resource_group.rg.name
  network_security_group_name = azurerm_network_security_group.mail.name
}

resource "azurerm_network_interface" "mail" {
  name                = "nic-${var.project}"
  location            = azurerm_resource_group.rg.location
  resource_group_name = azurerm_resource_group.rg.name

  ip_configuration {
    name                          = "primary"
    subnet_id                     = azurerm_subnet.mail.id
    private_ip_address_allocation = "Dynamic"
    public_ip_address_id          = azurerm_public_ip.mail.id
  }

  tags = local.tags
}

resource "azurerm_network_interface_security_group_association" "mail" {
  network_interface_id      = azurerm_network_interface.mail.id
  network_security_group_id = azurerm_network_security_group.mail.id
}

# Bind the subnet to our NSG too. Without this, the tenant auto-attaches an
# empty default-deny NSG at subnet level that blocks all inbound traffic
# (subnet + NIC NSGs are AND'd).
resource "azurerm_subnet_network_security_group_association" "mail" {
  subnet_id                 = azurerm_subnet.mail.id
  network_security_group_id = azurerm_network_security_group.mail.id
}
