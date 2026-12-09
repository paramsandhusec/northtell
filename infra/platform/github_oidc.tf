# Identities for the lab pipeline. GitHub Actions signs in to Azure with OIDC,
# so no client secret exists anywhere. Each job gets its own app:
#   plan:  runs on pull requests, can read the lab and its state.
#   apply: runs only in the production environment (maintainer approval),
#          can change resources in the lab resource group.
# Neither can grant roles, and neither has any role at subscription scope.

locals {
  github_repository = "paramsandhusec/northtell"

  # The repo uses GitHub's immutable OIDC subjects: owner and repo carry their
  # numeric IDs, so a renamed or re-created repo with the same name cannot
  # reuse this trust. Check with:
  #   gh api repos/paramsandhusec/northtell/actions/oidc/customization/sub
  github_subject_prefix = "repo:paramsandhusec@8758901/northtell@1436464908"

  lab_pipeline_identities = {
    plan = {
      display_name = "northtell-lab-plan"
      subject      = "${local.github_subject_prefix}:pull_request"
      lab_role     = "Reader"
    }
    apply = {
      display_name = "northtell-lab-apply"
      subject      = "${local.github_subject_prefix}:environment:production"
      lab_role     = "Contributor"
    }
  }

  # Storage Blob Data Contributor on the state container, limited by an ABAC
  # condition to the lab state blob. Listing blob names stays allowed, since
  # the azurerm backend lists the container on init. Every other blob action
  # (read, write, lease, delete) works on lab.tfstate only, so a pipeline token
  # cannot read or change the bootstrap or platform state.
  lab_state_condition = <<-EOT
    (
     (
      !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/read'} AND NOT SubOperationMatches{'Blob.List'})
      AND
      !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/write'})
      AND
      !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/add/action'})
      AND
      !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/delete'})
      AND
      !(ActionMatches{'Microsoft.Storage/storageAccounts/blobServices/containers/blobs/move/action'})
     )
     OR
     (
      @Resource[Microsoft.Storage/storageAccounts/blobServices/containers/blobs:path] StringEquals 'lab.tfstate'
     )
    )
  EOT
}

data "azuread_client_config" "current" {}

# Created here, not in the lab root, so the role scope exists before the
# pipeline first runs. The lab root reads it as a data source.
resource "azurerm_resource_group" "lab" {
  name     = "rg-northtell-lab"
  location = var.location
}

resource "azuread_application" "lab" {
  for_each = local.lab_pipeline_identities

  display_name     = each.value.display_name
  sign_in_audience = "AzureADMyOrg"
  owners           = [data.azuread_client_config.current.object_id]
}

resource "azuread_service_principal" "lab" {
  for_each = local.lab_pipeline_identities

  client_id = azuread_application.lab[each.key].client_id
  owners    = [data.azuread_client_config.current.object_id]
}

resource "azuread_application_federated_identity_credential" "lab" {
  #checkov:skip=CKV_AZURE_249: The check's repo pattern predates GitHub's immutable subjects (owner@id/repo@id) and rejects them. Subjects here are exact, with no wildcards; run "oidc" in tests/budget.tftest.hcl asserts them.
  for_each = local.lab_pipeline_identities

  application_id = azuread_application.lab[each.key].id
  display_name   = "github-${each.key}"
  description    = "GitHub Actions OIDC for ${local.github_repository}"
  issuer         = "https://token.actions.githubusercontent.com"
  audiences      = ["api://AzureADTokenExchange"]
  subject        = each.value.subject
}

resource "azurerm_role_assignment" "lab_rg" {
  for_each = local.lab_pipeline_identities

  scope                = azurerm_resource_group.lab.id
  role_definition_name = each.value.lab_role
  principal_id         = azuread_service_principal.lab[each.key].object_id
  principal_type       = "ServicePrincipal"
}

data "azurerm_storage_account" "state" {
  name                = var.state_storage_account_name
  resource_group_name = "rg-northtell-tfstate"
}

resource "azurerm_role_assignment" "lab_state" {
  for_each = local.lab_pipeline_identities

  scope                = "${data.azurerm_storage_account.state.id}/blobServices/default/containers/tfstate"
  role_definition_name = "Storage Blob Data Contributor"
  principal_id         = azuread_service_principal.lab[each.key].object_id
  principal_type       = "ServicePrincipal"
  condition            = local.lab_state_condition
  condition_version    = "2.0"
}
