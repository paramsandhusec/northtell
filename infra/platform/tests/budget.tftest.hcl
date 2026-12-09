# Unit test for the budget and the scheduled kill switch. It runs an apply
# against a mock provider, so it needs no Azure login and creates nothing.
# Apply, not plan, so resource IDs are known and asserts can compare one with
# another.

mock_provider "azurerm" {
  # The mock makes up random strings for IDs, but the provider checks that
  # IDs have the right Azure shape. Give the ones it checks a real shape.
  mock_data "azurerm_subscription" {
    defaults = {
      id              = "/subscriptions/00000000-0000-0000-0000-000000000000"
      subscription_id = "00000000-0000-0000-0000-000000000000"
    }
  }

  mock_data "azurerm_storage_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-tfstate/providers/Microsoft.Storage/storageAccounts/stexamplestate"
    }
  }

  # Both resource groups get this ID; only the lab one is used as a role scope.
  mock_resource "azurerm_resource_group" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-lab"
    }
  }

  mock_resource "azurerm_automation_account" {
    defaults = {
      id = "/subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-platform/providers/Microsoft.Automation/automationAccounts/aa-northtell-killswitch"
      identity = {
        principal_id = "11111111-1111-1111-1111-111111111111"
        tenant_id    = "22222222-2222-2222-2222-222222222222"
      }
    }
  }
}

mock_provider "azuread" {
  mock_data "azuread_client_config" {
    defaults = {
      object_id = "44444444-4444-4444-4444-444444444444"
    }
  }

  # Shaped defaults so every run applies; run "oidc" overrides them per app.
  mock_resource "azuread_application" {
    defaults = {
      id        = "/applications/00000000-0000-0000-0000-00000000000a"
      client_id = "00000000-0000-0000-0000-00000000000b"
    }
  }

  mock_resource "azuread_service_principal" {
    defaults = {
      object_id = "00000000-0000-0000-0000-00000000000c"
    }
  }
}

variables {
  alert_email                = "alerts@example.com"
  state_storage_account_name = "stexamplestate"
  # Example value only. The real threshold lives in the gitignored tfvars.
  kill_switch_threshold_cad = 75
}

run "budget_and_kill_switch" {
  command = apply

  # Budget: the existing guardrail-manual budget, alerts by email only.

  assert {
    condition     = azurerm_consumption_budget_subscription.monthly.name == "guardrail-manual"
    error_message = "Terraform must manage the existing guardrail-manual budget, not create a second one."
  }

  assert {
    condition     = azurerm_consumption_budget_subscription.monthly.amount == 100
    error_message = "The monthly budget must be 100 CAD."
  }

  assert {
    condition = (
      azurerm_consumption_budget_subscription.monthly.time_period[0].start_date == "2026-10-01T00:00:00Z" &&
      azurerm_consumption_budget_subscription.monthly.time_period[0].end_date == "2028-09-30T00:00:00Z"
    )
    error_message = "Budget dates must match the live guardrail-manual budget, or the import plan changes or replaces it."
  }

  assert {
    condition = toset([
      for n in azurerm_consumption_budget_subscription.monthly.notification :
      "${n.threshold} ${n.threshold_type}"
      ]) == toset([
      "50 Actual", "80 Actual", "90 Actual", "100 Actual", "100 Forecasted",
    ])
    error_message = "Budget alerts must be 50, 80, 90 and 100 percent actual, plus 100 percent forecasted."
  }

  assert {
    condition = alltrue([
      for n in azurerm_consumption_budget_subscription.monthly.notification :
      try(length(n.contact_groups), 0) == 0
    ])
    error_message = "Budget alerts only send email. The scheduled job is the kill switch, so no alert may call an action group."
  }

  # Automation account: nothing outside Azure needs to call it.

  assert {
    condition     = azurerm_automation_account.kill_switch.identity[0].type == "SystemAssigned"
    error_message = "The automation account must log in with its own system-assigned identity."
  }

  assert {
    condition     = azurerm_automation_account.kill_switch.public_network_access_enabled == false
    error_message = "Public network access must be off. A schedule starts the runbook from inside Azure."
  }

  assert {
    condition     = azurerm_automation_account.kill_switch.local_authentication_enabled == false
    error_message = "Local auth must be off. With no webhook, nothing needs it."
  }

  assert {
    condition = (
      azurerm_automation_runbook.stop_lab_vms.runbook_type == "PowerShell" &&
      azurerm_automation_runbook.stop_lab_vms.runtime_environment_name == "PowerShell-7.2"
    )
    error_message = "The runbook must run on PowerShell 7.2, set through a runtime environment. The older PowerShell72 type reads back as PowerShell and forces a replacement on every plan."
  }

  # Schedule: every 4 hours, linked to the runbook, with the right inputs.

  assert {
    condition     = azurerm_automation_schedule.cost_check.frequency == "Hour" && azurerm_automation_schedule.cost_check.interval == 4
    error_message = "The kill switch must check cost every 4 hours."
  }

  assert {
    condition = (
      azurerm_automation_job_schedule.kill_switch.schedule_name == azurerm_automation_schedule.cost_check.name &&
      azurerm_automation_job_schedule.kill_switch.runbook_name == azurerm_automation_runbook.stop_lab_vms.name
    )
    error_message = "The cost-check schedule must start the Stop-LabVMs runbook."
  }

  assert {
    condition = azurerm_automation_job_schedule.kill_switch.parameters == tomap({
      subscriptionids = "00000000-0000-0000-0000-000000000000"
      thresholdcad    = "75"
    })
    error_message = "With no lab subscriptions set, the job must check this subscription only, against the threshold variable."
  }

  # Roles: stop VMs and read cost in each subscription, and nothing more.

  assert {
    condition = toset([
      for r in values(azurerm_role_assignment.kill_switch_vm_contributor) :
      "${r.role_definition_name} ${r.scope} ${r.principal_id}"
      ]) == toset([
      "Virtual Machine Contributor /subscriptions/00000000-0000-0000-0000-000000000000 11111111-1111-1111-1111-111111111111",
    ])
    error_message = "The automation identity must get Virtual Machine Contributor on each checked subscription."
  }

  assert {
    condition = toset([
      for r in values(azurerm_role_assignment.kill_switch_cost_reader) :
      "${r.role_definition_name} ${r.scope} ${r.principal_id}"
      ]) == toset([
      "Cost Management Reader /subscriptions/00000000-0000-0000-0000-000000000000 11111111-1111-1111-1111-111111111111",
    ])
    error_message = "The automation identity must get Cost Management Reader on each checked subscription."
  }
}

run "second_subscription" {
  command = apply

  variables {
    lab_subscription_ids = ["33333333-3333-3333-3333-333333333333"]
  }

  assert {
    condition     = azurerm_automation_job_schedule.kill_switch.parameters["subscriptionids"] == "00000000-0000-0000-0000-000000000000,33333333-3333-3333-3333-333333333333"
    error_message = "The job must add up this subscription and every lab subscription."
  }

  assert {
    condition = toset([for r in values(azurerm_role_assignment.kill_switch_vm_contributor) : r.scope]) == toset([
      "/subscriptions/00000000-0000-0000-0000-000000000000",
      "/subscriptions/33333333-3333-3333-3333-333333333333",
    ])
    error_message = "Virtual Machine Contributor must cover every checked subscription."
  }

  assert {
    condition = toset([for r in values(azurerm_role_assignment.kill_switch_cost_reader) : r.scope]) == toset([
      "/subscriptions/00000000-0000-0000-0000-000000000000",
      "/subscriptions/33333333-3333-3333-3333-333333333333",
    ])
    error_message = "Cost Management Reader must cover every checked subscription."
  }
}

run "oidc" {
  command = apply

  # Own state: the runs above already created these resources with the mock
  # defaults, and overrides only apply when a resource is created.
  state_key = "oidc"

  # Give each lab identity its own IDs so the asserts can tell them apart.

  override_resource {
    target = azuread_application.lab["plan"]
    values = {
      id        = "/applications/55555555-5555-5555-5555-555555555555"
      client_id = "66666666-6666-6666-6666-666666666666"
    }
  }

  override_resource {
    target = azuread_application.lab["apply"]
    values = {
      id        = "/applications/77777777-7777-7777-7777-777777777777"
      client_id = "88888888-8888-8888-8888-888888888888"
    }
  }

  override_resource {
    target = azuread_service_principal.lab["plan"]
    values = {
      object_id = "99999999-9999-9999-9999-999999999999"
    }
  }

  override_resource {
    target = azuread_service_principal.lab["apply"]
    values = {
      object_id = "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa"
    }
  }

  # Apps: one per pipeline job, owned by the maintainer.

  assert {
    condition = toset([for a in values(azuread_application.lab) : a.display_name]) == toset([
      "northtell-lab-plan", "northtell-lab-apply",
    ])
    error_message = "There must be exactly two apps: northtell-lab-plan and northtell-lab-apply."
  }

  # Federated credentials: plan trusts pull requests, apply trusts only the
  # production environment, both from GitHub's issuer with Azure's audience.

  assert {
    condition = toset([
      for k, c in azuread_application_federated_identity_credential.lab :
      "${k} ${c.application_id} ${c.issuer} ${join(",", c.audiences)} ${c.subject}"
      ]) == toset([
      "plan /applications/55555555-5555-5555-5555-555555555555 https://token.actions.githubusercontent.com api://AzureADTokenExchange repo:paramsandhusec@8758901/northtell@1436464908:pull_request",
      "apply /applications/77777777-7777-7777-7777-777777777777 https://token.actions.githubusercontent.com api://AzureADTokenExchange repo:paramsandhusec@8758901/northtell@1436464908:environment:production",
    ])
    error_message = "Plan must trust <repo>:pull_request and apply must trust <repo>:environment:production, where <repo> is GitHub's immutable prefix repo:paramsandhusec@8758901/northtell@1436464908, both with GitHub's issuer and the api://AzureADTokenExchange audience."
  }

  # Roles: Reader (plan) or Contributor (apply) on the lab resource group,
  # and blob access to the state container for both.

  assert {
    condition     = azurerm_resource_group.lab.name == "rg-northtell-lab"
    error_message = "The platform root must create rg-northtell-lab, so the role scope exists before the lab root runs."
  }

  assert {
    condition = toset(concat(
      [for r in values(azurerm_role_assignment.lab_rg) : "${r.role_definition_name} ${r.scope} ${r.principal_id}"],
      [for r in values(azurerm_role_assignment.lab_state) : "${r.role_definition_name} ${r.scope} ${r.principal_id}"],
      )) == toset([
      "Reader /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-lab 99999999-9999-9999-9999-999999999999",
      "Contributor /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-lab aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
      "Storage Blob Data Contributor /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-tfstate/providers/Microsoft.Storage/storageAccounts/stexamplestate/blobServices/default/containers/tfstate 99999999-9999-9999-9999-999999999999",
      "Storage Blob Data Contributor /subscriptions/00000000-0000-0000-0000-000000000000/resourceGroups/rg-northtell-tfstate/providers/Microsoft.Storage/storageAccounts/stexamplestate/blobServices/default/containers/tfstate aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa",
    ])
    error_message = "Plan gets Reader and apply gets Contributor on rg-northtell-lab; both get Storage Blob Data Contributor on the state container, and nothing else."
  }

  assert {
    condition = alltrue([
      for r in concat(values(azurerm_role_assignment.lab_rg), values(azurerm_role_assignment.lab_state)) :
      !can(regex("^/subscriptions/[^/]+/?$", r.scope))
    ])
    error_message = "No pipeline identity may hold a role at subscription scope."
  }

  assert {
    condition = alltrue([
      for r in concat(values(azurerm_role_assignment.lab_rg), values(azurerm_role_assignment.lab_state)) :
      !contains(["Owner", "User Access Administrator", "Role Based Access Control Administrator"], r.role_definition_name)
    ])
    error_message = "No pipeline identity may hold a role that can write role assignments."
  }

  # State: blob access is limited to lab.tfstate, so a pipeline token cannot
  # read or change the bootstrap or platform state in the same container.

  assert {
    condition = alltrue([
      for r in values(azurerm_role_assignment.lab_state) :
      r.condition_version == "2.0" && strcontains(r.condition, "StringEquals 'lab.tfstate'")
    ])
    error_message = "Each state role assignment must carry a condition that limits blob access to lab.tfstate."
  }

  # Outputs: the client IDs the maintainer stores for the workflows.

  assert {
    condition     = output.lab_plan_client_id == "66666666-6666-6666-6666-666666666666" && output.lab_apply_client_id == "88888888-8888-8888-8888-888888888888"
    error_message = "lab_plan_client_id and lab_apply_client_id must be the client IDs of the two apps."
  }
}
