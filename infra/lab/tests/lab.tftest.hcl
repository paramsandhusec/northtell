# Unit test for the lab network. It runs against a mock provider, so it needs
# no Azure login and creates nothing.

mock_provider "azurerm" {
  mock_data "azurerm_resource_group" {
    defaults = {
      id       = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-lab"
      location = "canadacentral"
    }
  }
}

run "lab_network" {
  command = apply

  assert {
    condition     = azurerm_virtual_network.lab.name == "vnet-northtell-lab"
    error_message = "The lab network must be named vnet-northtell-lab."
  }

  assert {
    condition     = azurerm_virtual_network.lab.address_space == toset(["10.20.0.0/16"])
    error_message = "The lab network must use 10.20.0.0/16."
  }

  assert {
    condition     = azurerm_virtual_network.lab.resource_group_name == data.azurerm_resource_group.lab.name && data.azurerm_resource_group.lab.name == "rg-northtell-lab"
    error_message = "The lab network must go in rg-northtell-lab, read as a data source from the platform root."
  }

  assert {
    condition     = azurerm_virtual_network.lab.location == "canadacentral"
    error_message = "The lab network must follow the resource group's region, canadacentral."
  }
}
