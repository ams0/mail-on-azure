terraform {
  required_version = ">= 1.6.0"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 4.0"
    }
    random = {
      source  = "hashicorp/random"
      version = "~> 3.6"
    }
  }
}

provider "azurerm" {
  features {}

  # Storage account has shared_access_key_enabled = false; data-plane reads
  # (refresh of queue/table/file/blob properties) must use Azure AD.
  storage_use_azuread = true
}

data "azurerm_client_config" "current" {}

resource "azurerm_resource_group" "rg" {
  name     = "rg-${var.project}"
  location = var.location
  tags     = local.tags
}

locals {
  # SecurityControl/CostControl=Ignore exempt these resources from MCAPS
  # auto-remediation in this tenant (otherwise, e.g., storage shared-key
  # settings get silently flipped). Every resource consumes this map.
  tags = {
    project         = var.project
    domain          = var.domain
    SecurityControl = "Ignore"
    CostControl     = "Ignore"
  }
}
