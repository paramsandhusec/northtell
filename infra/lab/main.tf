# The lab network. The resource group belongs to the platform root, which
# also grants the pipeline its roles on it, so this root only reads it.

data "azurerm_resource_group" "lab" {
  name = "rg-northtell-lab"
}

resource "azurerm_virtual_network" "lab" {
  name                = "vnet-northtell-lab"
  location            = data.azurerm_resource_group.lab.location
  resource_group_name = data.azurerm_resource_group.lab.name
  address_space       = ["10.20.0.0/16"]
}
