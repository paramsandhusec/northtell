# Terraform and provider versions for the lab root. Same constraint as the
# platform root; Dependabot keeps the lock files in step.

terraform {
  required_version = ">= 1.17.1"

  required_providers {
    azurerm = {
      source  = "hashicorp/azurerm"
      version = "~> 5.13"
    }
  }
}

# The pipeline signs in with azure/login (OIDC); the provider uses that Azure
# CLI session. ARM_SUBSCRIPTION_ID comes from the workflow environment.
# The pipeline identities have no subscription-scope role, so they cannot
# register resource providers. The maintainer registers any new ones.
provider "azurerm" {
  features {}
  resource_provider_registrations = "none"
}
