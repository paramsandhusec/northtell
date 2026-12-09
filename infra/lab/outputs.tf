# Values later lab changes (subnets, peering) build on.

output "vnet_id" {
  description = "ID of vnet-northtell-lab."
  value       = azurerm_virtual_network.lab.id
}
