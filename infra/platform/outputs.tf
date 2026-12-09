# Values other roots and checks need from the platform root.

output "automation_account_name" {
  description = "Name of the automation account that runs Stop-LabVMs."
  value       = azurerm_automation_account.kill_switch.name
}

output "lab_plan_client_id" {
  description = "Client ID of northtell-lab-plan. Store it as the AZURE_PLAN_CLIENT_ID secret."
  value       = azuread_application.lab["plan"].client_id
}

output "lab_apply_client_id" {
  description = "Client ID of northtell-lab-apply. Store it as the AZURE_APPLY_CLIENT_ID secret."
  value       = azuread_application.lab["apply"].client_id
}
